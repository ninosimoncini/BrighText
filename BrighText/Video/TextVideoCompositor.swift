//
//  TextVideoCompositor.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import AVFoundation
import CoreImage
import CoreVideo
import os
import VideoToolbox

/// One instruction spanning the whole clip: which track to read, how to make it upright,
/// and the pre-rendered (static) text overlay.
nonisolated final class TextOverlayInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = false
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

    let trackID: CMPersistentTrackID
    let geometry: VideoGeometry
    let overlay: CIImage?
    /// Static HDR metadata stamped on every output frame (nil leaves frames untagged).
    let metadata: HDRStaticMetadata?
    /// Output cadence, for the per-frame Dolby Vision analysis.
    let frameRate: Float

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, geometry: VideoGeometry, overlay: CIImage?,
         metadata: HDRStaticMetadata? = nil, frameRate: Float = 30) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.geometry = geometry
        self.overlay = overlay
        self.metadata = metadata
        self.frameRate = frameRate
        self.requiredSourceTrackIDs = [NSNumber(value: trackID)]
    }
}

/// Composites the HDR text over each frame and writes 10-bit HLG / BT.2020 frames.
///
/// Source frames arrive untouched (`supportsHDRSourceFrames`), so Core Image decodes
/// them with their own tags: SDR BT.709 white lands at 1.0 (→ HLG 75%, 203 nits) and
/// HLG/PQ sources keep their levels. Only the text goes above 1.0.
nonisolated final class TextVideoCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    static let outputPixelFormat = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange

    private let context = HDR.makeContext(cacheIntermediates: false)
    /// Generates Dolby Vision 8.4 per-frame metadata (the RPU iPhone recordings carry), so
    /// Photos and other apps tone-map our HLG frames from their real brightness.
    /// (The generator exists on devices and Macs only; the Simulator SDK doesn't ship it.)
    #if !targetEnvironment(simulator)
    private let dolbyVision = OSAllocatedUnfairLock<VTHDRPerFrameMetadataGenerationSession?>(uncheckedState: nil)
    #endif

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [
            kCVPixelBufferPixelFormatTypeKey as String: [
                kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                kCVPixelFormatType_64RGBAHalf,
                kCVPixelFormatType_32BGRA,
            ],
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: any Sendable](),
        ]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: Self.outputPixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: any Sendable](),
        ]
    }

    var supportsHDRSourceFrames: Bool { true }
    var supportsWideColorSourceFrames: Bool { true }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? TextOverlayInstruction,
              let source = request.sourceFrame(byTrackID: instruction.trackID),
              let output = request.renderContext.newPixelBuffer()
        else {
            request.finish(with: NSError(domain: "BrighText", code: 1,
                                         userInfo: [NSLocalizedDescriptionKey: "Missing video frame"]))
            return
        }
        Self.tagHLG(output)
        let frame = instruction.geometry.upright(CIImage(cvPixelBuffer: source))
        let composed = instruction.overlay.map { $0.composited(over: frame) } ?? frame
        let size = request.renderContext.size
        context.render(composed, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: HDR.hlg)
        if let metadata = instruction.metadata {
            metadata.attach(to: output)
            attachDolbyVision(to: output, frameRate: instruction.frameRate)
        }
        request.finish(withComposedVideoFrame: output)
    }

    func cancelAllPendingVideoCompositionRequests() {}

    private func attachDolbyVision(to buffer: CVPixelBuffer, frameRate: Float) {
        #if !targetEnvironment(simulator)
        dolbyVision.withLockUnchecked { session in
            if session == nil {
                session = try? VTHDRPerFrameMetadataGenerationSession(framesPerSecond: max(1, frameRate),
                                                                     hdrFormats: [.dolbyVision])
            }
            // Best effort: devices without the generator still get a valid HLG file.
            try? session?.attachMetadata(to: buffer, sceneChange: false)
        }
        #endif
    }

    /// Core Image picks the RGB→YCbCr matrix from these attachments; the encoder reads them too.
    static func tagHLG(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
    }
}
