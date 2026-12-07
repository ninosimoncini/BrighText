//
//  HDRMetadata.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import AVFoundation
import CoreImage
import CoreVideo

/// Static HDR metadata written into exported videos, plus the measurement behind it.
///
/// iPhone HDR videos carry an ambient-viewing-environment box and per-frame Dolby Vision
/// metadata. We add those, and also the HDR10-style static metadata (mastering display and
/// content light level) so players that tone-map HLG know how bright the content really is
/// instead of assuming everything may reach 1000 nits.
nonisolated struct HDRStaticMetadata: Equatable, Sendable {
    /// Brightest pixel in the clip, in nits (max of R, G, B in BT.2020).
    var maxCLL: Int
    /// Brightest frame-average light level, in nits.
    var maxFALL: Int

    /// SMPTE ST 2086 mastering display: Display P3 primaries, D65, 1000 / 0.005 nits —
    /// the class of display BrighText's preview runs on.
    static let masteringDisplayColorVolume: Data = {
        var d = Data()
        // Order is green, blue, red (x, y in 0.00002 units), then the white point.
        for v: UInt16 in [13250, 34500, 7500, 3000, 34000, 16000, 15635, 16450] { d.appendBigEndian(v) }
        d.appendBigEndian(UInt32(HDR.peakNits * 10_000)) // max luminance, 0.0001 nit units
        d.appendBigEndian(UInt32(50))                     // min luminance 0.005 nit
        return d
    }()

    /// Same bytes as the `amve` box in iPhone recordings: 314 lux, D65 surround.
    static let ambientViewingEnvironment: Data = {
        var d = Data()
        d.appendBigEndian(UInt32(3_140_000))
        d.appendBigEndian(UInt16(15635))
        d.appendBigEndian(UInt16(16450))
        return d
    }()

    /// CEA-861.3 content light level: MaxCLL, MaxFALL as big-endian 16-bit nits.
    var contentLightLevelInfo: Data {
        var d = Data()
        d.appendBigEndian(UInt16(clamping: maxCLL))
        d.appendBigEndian(UInt16(clamping: maxFALL))
        return d
    }

    /// Tags a rendered frame; the encoder copies these into the file's sample description.
    func attach(to buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferMasteringDisplayColorVolumeKey,
                              Self.masteringDisplayColorVolume as CFData, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferContentLightLevelInfoKey,
                              contentLightLevelInfo as CFData, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferAmbientViewingEnvironmentKey,
                              Self.ambientViewingEnvironment as CFData, .shouldPropagate)
    }
}

/// Measures the light levels of the finished picture (media + text) on a few frames.
nonisolated enum LightLevelAnalyzer {
    /// Max component and average-of-max-component of one composed frame, in nits.
    static func measure(_ image: CIImage, context: CIContext) -> (peak: Double, average: Double) {
        let bt2020 = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!
        let maxComponent = image.matchedFromWorkingSpace(to: bt2020)?
            .applyingFilter("CIMaximumComponent") ?? image
        let extent = image.extent
        func reduce(_ filter: String) -> Double {
            let reduced = maxComponent.applyingFilter(filter, parameters: [kCIInputExtentKey: CIVector(cgRect: extent)])
            var px = [Float](repeating: 0, count: 4)
            context.render(reduced, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBAf, colorSpace: nil)
            return Double(max(0, px[0])) * HDR.referenceWhiteNits
        }
        return (reduce("CIAreaMaximum"), reduce("CIAreaAverage"))
    }

    /// Samples up to `samples` frames spread over the clip, composited exactly like the export.
    static func analyze(asset: AVAsset, track: AVAssetTrack, info: VideoInfo, overlay: CIImage?,
                        samples: Int = 8) -> HDRStaticMetadata {
        let context = HDR.makeContext(cacheIntermediates: false)
        var peak = 0.0, average = 0.0
        let duration = max(info.duration.seconds, info.frameDuration.seconds)
        for i in 0..<max(1, samples) {
            let t = duration * (Double(i) + 0.5) / Double(max(1, samples))
            guard let frame = decodeFrame(asset: asset, track: track, at: t, info: info) else { continue }
            let upright = info.geometry.upright(frame)
            let composed = overlay.map { $0.composited(over: upright) } ?? upright
            let m = measure(composed.cropped(to: CGRect(origin: .zero, size: info.geometry.renderSize)), context: context)
            peak = max(peak, m.peak)
            average = max(average, m.average)
        }
        // A clip we couldn't sample still gets honest bounds: HLG peak / SDR white.
        if peak == 0 { peak = info.isHDR || overlay != nil ? HDR.peakNits : HDR.referenceWhiteNits }
        if average == 0 { average = HDR.referenceWhiteNits / 2 }
        let cll = min(HDR.peakNits, peak.rounded(.up))
        return HDRStaticMetadata(maxCLL: Int(cll), maxFALL: Int(min(cll, average.rounded(.up))))
    }

    private static func decodeFrame(asset: AVAsset, track: AVAssetTrack, at seconds: Double,
                                    info: VideoInfo) -> CIImage? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let start = CMTime(seconds: seconds, preferredTimescale: 60_000)
        reader.timeRange = CMTimeRange(start: start, duration: CMTimeMultiply(info.frameDuration, multiplier: 2))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        defer { reader.cancelReading() }
        while let sample = output.copyNextSampleBuffer() {
            if let buffer = CMSampleBufferGetImageBuffer(sample) { return CIImage(cvImageBuffer: buffer) }
        }
        return nil
    }
}

private extension Data {
    nonisolated mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
