//
//  VideoExporter.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import AVFoundation
import CoreImage
import VideoToolbox

nonisolated enum VideoExportError: LocalizedError {
    case noVideoTrack
    case cannotAddInput
    case readerFailed(Error?)
    case writerFailed(Error?)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: "This file has no video track."
        case .cannotAddInput: "The video can't be encoded on this device."
        case .readerFailed(let e): "Couldn't read the video. \(e?.localizedDescription ?? "")"
        case .writerFailed(let e): "Couldn't write the video. \(e?.localizedDescription ?? "")"
        }
    }
}

/// Facts about a source clip, loaded once.
nonisolated struct VideoInfo: Sendable {
    let geometry: VideoGeometry
    let duration: CMTime
    let frameDuration: CMTime
    let nominalFrameRate: Float
    let estimatedDataRate: Float
    let isHDR: Bool

    static func load(_ asset: AVAsset) async throws -> (VideoInfo, AVAssetTrack) {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoExportError.noVideoTrack
        }
        let (naturalSize, transform, nominal, minDuration, dataRate) = try await track.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .minFrameDuration, .estimatedDataRate)
        let duration = try await asset.load(.duration)
        let hdr = try await track.load(.mediaCharacteristics).contains(.containsHDRVideo)
        let info = VideoInfo(
            geometry: VideoGeometry(naturalSize: naturalSize, preferredTransform: transform),
            duration: duration,
            frameDuration: frameDuration(nominal: nominal, minimum: minDuration),
            nominalFrameRate: nominal,
            estimatedDataRate: dataRate,
            isHDR: hdr)
        return (info, track)
    }

    /// Keeps the source cadence: prefer the nominal rate (snapped to NTSC rates), fall back to
    /// the track's shortest frame duration.
    static func frameDuration(nominal: Float, minimum: CMTime) -> CMTime {
        if nominal > 0 {
            let rate = Double(nominal)
            for ntsc in [23.976, 29.97, 59.94, 119.88] where abs(rate - ntsc) < 0.01 {
                return CMTime(value: 1001, timescale: CMTimeScale((ntsc * 1001 / 1000).rounded() * 1000))
            }
            if abs(rate - rate.rounded()) < 0.01 { return CMTime(value: 1, timescale: CMTimeScale(rate.rounded())) }
            return CMTime(seconds: 1 / rate, preferredTimescale: 60_000)
        }
        if minimum.isValid, minimum.seconds > 0 { return minimum }
        return CMTime(value: 1, timescale: 30)
    }

    var frameRate: Double { 1 / frameDuration.seconds }
}

/// Re-encodes a clip as HEVC Main10 HLG / BT.2020 with the text composited in.
nonisolated enum VideoExporter {
    static func makeVideoComposition(info: VideoInfo, trackID: CMPersistentTrackID,
                                     layers: [TextOverlay]) -> AVMutableVideoComposition {
        makeVideoComposition(info: info, trackID: trackID,
                             overlay: TextRenderer.overlayImage(for: layers, canvasSize: info.geometry.renderSize),
                             metadata: nil)
    }

    static func makeVideoComposition(info: VideoInfo, trackID: CMPersistentTrackID, overlay: CIImage?,
                                     metadata: HDRStaticMetadata?) -> AVMutableVideoComposition {
        let renderSize = info.geometry.renderSize
        let instruction = TextOverlayInstruction(
            timeRange: CMTimeRange(start: .zero, duration: info.duration),
            trackID: trackID,
            geometry: info.geometry,
            overlay: overlay,
            metadata: metadata,
            frameRate: Float(info.frameRate))
        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = TextVideoCompositor.self
        composition.instructions = [instruction]
        composition.renderSize = renderSize
        composition.frameDuration = info.frameDuration
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_2100_HLG
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020
        return composition
    }

    static func videoSettings(for info: VideoInfo, metadata: HDRStaticMetadata? = nil) -> [String: Any] {
        let size = info.geometry.renderSize
        let pixelsPerSecond = Double(size.width * size.height) * info.frameRate
        // ~0.1 bit/pixel is visually transparent for HEVC 10-bit; never go below the source.
        let bitrate = min(150_000_000, max(6_000_000, pixelsPerSecond * 0.1, Double(info.estimatedDataRate) * 1.25))
        var compression: [String: Any] = [
            AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
            AVVideoAverageBitRateKey: Int(bitrate),
            AVVideoExpectedSourceFrameRateKey: Int(info.frameRate.rounded()),
            AVVideoMaxKeyFrameIntervalKey: max(1, Int(info.frameRate.rounded())),
            AVVideoAllowFrameReorderingKey: true,
        ]
        if let metadata {
            // HDR10-style static metadata (mdcv / clli boxes and SEI), alongside the
            // per-frame Dolby Vision metadata attached by the compositor.
            compression[kVTCompressionPropertyKey_MasteringDisplayColorVolume as String] =
                HDRStaticMetadata.masteringDisplayColorVolume
            compression[kVTCompressionPropertyKey_ContentLightLevelInfo as String] = metadata.contentLightLevelInfo
            compression[kVTCompressionPropertyKey_PreserveDynamicHDRMetadata as String] = true
        }
        return [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ],
            AVVideoCompressionPropertiesKey: compression,
        ]
    }

    /// - Parameter progress: 0...1, called from a background queue.
    @concurrent
    static func export(source: URL, layers: [TextOverlay], to destination: URL,
                       progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        try? FileManager.default.removeItem(at: destination)
        let asset = AVURLAsset(url: source)
        let (info, videoTrack) = try await VideoInfo.load(asset)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)

        // Light levels of the finished picture, for the file's HDR static metadata.
        let overlay = TextRenderer.overlayImage(for: layers, canvasSize: info.geometry.renderSize)
        let metadata = LightLevelAnalyzer.analyze(asset: asset, track: videoTrack, info: info, overlay: overlay)
        progress(0.02)

        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
        writer.shouldOptimizeForNetworkUse = true

        // Video: decode → custom compositor (HDR text) → 10-bit HLG frames → HEVC Main10.
        let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: [videoTrack], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: TextVideoCompositor.outputPixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        videoOutput.videoComposition = makeVideoComposition(info: info, trackID: videoTrack.trackID,
                                                            overlay: overlay, metadata: metadata)
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw VideoExportError.readerFailed(nil) }
        reader.add(videoOutput)

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings(for: info, metadata: metadata))
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { throw VideoExportError.cannotAddInput }
        writer.add(videoInput)

        var pumps = [SamplePump(output: videoOutput, input: videoInput, duration: info.duration,
                                progress: progress)]

        // Audio: passed through bit-exact. iPhone clips carry stereo AAC plus a disabled
        // spatial-audio (APAC) alternate that falls back to it; keep that structure so only
        // one of them ever plays.
        var audioInputs: [(track: AVAssetTrack, input: AVAssetWriterInput, enabled: Bool)] = []
        for track in audioTracks {
            let (hint, enabled) = try await track.load(.formatDescriptions, .isEnabled)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: hint.first)
            input.expectsMediaDataInRealTime = false
            if let language = try? await track.load(.languageCode) { input.languageCode = language }
            guard reader.canAdd(output), writer.canAdd(input) else { continue }
            reader.add(output)
            writer.add(input)
            audioInputs.append((track, input, enabled))
            pumps.append(SamplePump(output: output, input: input, duration: info.duration, progress: nil))
        }
        try await linkAudioAlternates(audioInputs, writer: writer)

        guard reader.startReading() else { throw VideoExportError.readerFailed(reader.error) }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw VideoExportError.writerFailed(writer.error)
        }
        writer.startSession(atSourceTime: .zero)

        let box = UncheckedBox((reader, writer))
        try await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                for pump in pumps { group.addTask { await pump.run() } }
            }
            try Task.checkCancellation()
        } onCancel: {
            box.value.0.cancelReading()
            box.value.1.cancelWriting()
        }

        if reader.status == .failed {
            writer.cancelWriting()
            throw VideoExportError.readerFailed(reader.error)
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw VideoExportError.writerFailed(writer.error) }
        progress(1)
    }
}

extension VideoExporter {
    /// One enabled default track; the rest become disabled alternates (with their fallback link).
    nonisolated fileprivate static func linkAudioAlternates(
        _ inputs: [(track: AVAssetTrack, input: AVAssetWriterInput, enabled: Bool)],
        writer: AVAssetWriter
    ) async throws {
        guard inputs.count > 1 else { return }
        let primary = inputs.first(where: \.enabled) ?? inputs[0]
        for item in inputs {
            item.input.marksOutputTrackAsEnabled = item.input === primary.input
            let fallbacks = try await item.track.loadAssociatedTracks(ofType: .audioFallback)
            for fallback in fallbacks {
                guard let target = inputs.first(where: { $0.track.trackID == fallback.trackID }),
                      item.input.canAddTrackAssociation(withTrackOf: target.input, type: AVAssetTrack.AssociationType.audioFallback.rawValue)
                else { continue }
                item.input.addTrackAssociation(withTrackOf: target.input, type: AVAssetTrack.AssociationType.audioFallback.rawValue)
            }
        }
        let group = AVAssetWriterInputGroup(inputs: inputs.map(\.input), defaultInput: primary.input)
        if writer.canAdd(group) { writer.add(group) }
    }
}

nonisolated struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Moves samples from one reader output to one writer input on its own queue.
nonisolated private final class SamplePump: @unchecked Sendable {
    private let output: AVAssetReaderOutput
    private let input: AVAssetWriterInput
    private let duration: CMTime
    private let progress: (@Sendable (Double) -> Void)?
    private let queue = DispatchQueue(label: "BrighText.export.pump", qos: .userInitiated)
    private var finished = false

    init(output: AVAssetReaderOutput, input: AVAssetWriterInput, duration: CMTime,
         progress: (@Sendable (Double) -> Void)?) {
        self.output = output
        self.input = input
        self.duration = duration
        self.progress = progress
    }

    func run() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) { [self] in
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer(), input.append(sample) else {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                    if let progress, duration.seconds > 0 {
                        let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                        progress(min(0.99, max(0, t / duration.seconds)))
                    }
                }
            }
        }
    }
}
