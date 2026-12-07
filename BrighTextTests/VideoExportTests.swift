//
//  VideoExportTests.swift
//  BrighTextTests
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import AVFoundation
import CoreImage
import Testing
@testable import BrighText

@Suite("Video export", .serialized)
struct VideoExportTests {
    /// HLG 10-bit video-range luma codes: SDR reference white (75%) and peak (100%).
    static let hlgReferenceWhiteY = 721
    static let hlgPeakY = 940

    static let peakOverlay = TextOverlay(text: "GLOW", weight: .condensedBlack, color: .white,
                                         brightness: HDR.maxBrightness, center: CGPoint(x: 0.5, y: 0.5),
                                         relativeSize: 0.35)

    @Test("SDR source exports as HEVC Main10, HLG, BT.2020 with audio and frame rate kept")
    func exportTags() async throws {
        let source = try await TestMedia.makeSDRVideo()
        let output = TestMedia.temporaryURL("mov")
        try await VideoExporter.export(source: source, layers: [Self.peakOverlay], to: output)

        let asset = AVURLAsset(url: output)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let format = try #require(try await track.load(.formatDescriptions).first)

        // Codec + tags in the sample description ('colr' nclx atom).
        #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC)
        func ext(_ key: CFString) -> String? {
            CMFormatDescriptionGetExtension(format, extensionKey: key) as? String
        }
        #expect(ext(kCMFormatDescriptionExtension_ColorPrimaries) == kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String)
        #expect(ext(kCMFormatDescriptionExtension_TransferFunction) == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
        #expect(ext(kCMFormatDescriptionExtension_YCbCrMatrix) == kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 as String)

        // 10-bit Main10, straight from the HEVC decoder configuration record.
        let hvcC = try #require(TestMedia.hvcC(format))
        #expect(hvcC.count > 22)
        #expect(hvcC[1] & 0x1F == 2, "general_profile_idc should be Main10 (2)")
        #expect(Int(hvcC[17] & 0x07) + 8 == 10, "luma bit depth")
        #expect(Int(hvcC[18] & 0x07) + 8 == 10, "chroma bit depth")
        if let bits = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int {
            #expect(bits == 10)
        }

        // AVFoundation itself classifies the track as HDR.
        let characteristics = try await track.load(.mediaCharacteristics)
        #expect(characteristics.contains(.containsHDRVideo))

        // Frame rate, size, duration and audio preserved.
        #expect(abs(try await track.load(.nominalFrameRate) - 30) < 0.5)
        #expect(try await track.load(.naturalSize) == CGSize(width: 640, height: 360))
        #expect(abs(try await asset.load(.duration).seconds - 1) < 0.1)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        #expect(audio.count == 1)
        let audioFormat = try #require(try await audio.first?.load(.formatDescriptions).first)
        #expect(CMFormatDescriptionGetMediaSubType(audioFormat) == kAudioFormatMPEG4AAC)
    }

    @Test("HDR static metadata: mastering display, measured light levels, viewing environment")
    func staticMetadata() async throws {
        let source = try await TestMedia.makeSDRVideo(withAudio: false)
        func metadata(_ layer: TextOverlay) async throws -> (cll: Int, fall: Int, format: CMFormatDescription) {
            let output = TestMedia.temporaryURL("mov")
            try await VideoExporter.export(source: source, layers: [layer], to: output)
            let track = try #require(try await AVURLAsset(url: output).loadTracks(withMediaType: .video).first)
            let format = try #require(try await track.load(.formatDescriptions).first)
            let clli = try #require(CMFormatDescriptionGetExtension(
                format, extensionKey: kCMFormatDescriptionExtension_ContentLightLevelInfo) as? Data)
            #expect(clli.count == 4)
            return (Int(clli[0]) << 8 | Int(clli[1]), Int(clli[2]) << 8 | Int(clli[3]), format)
        }
        let peak = try await metadata(Self.peakOverlay)
        // Text at full glow is the brightest thing: MaxCLL is the 1000-nit peak.
        #expect(peak.cll >= 990 && peak.cll <= 1000, "MaxCLL \(peak.cll)")
        // Frame average: half white (203), half gray, plus some text.
        #expect(peak.fall > 100 && peak.fall < 400, "MaxFALL \(peak.fall)")
        let mdcv = CMFormatDescriptionGetExtension(peak.format,
                                                   extensionKey: kCMFormatDescriptionExtension_MasteringDisplayColorVolume) as? Data
        #expect(mdcv == HDRStaticMetadata.masteringDisplayColorVolume)
        #expect(mdcv?.count == 24)
        let amve = CMFormatDescriptionGetExtension(peak.format,
                                                   extensionKey: kCMFormatDescriptionExtension_AmbientViewingEnvironment) as? Data
        #expect(amve == HDRStaticMetadata.ambientViewingEnvironment)
        #if !targetEnvironment(simulator)
        // Like iPhone recordings: Dolby Vision 8.4 configuration next to the HEVC one.
        let atoms = CMFormatDescriptionGetExtension(
            peak.format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        #expect(atoms?["dvvC"] != nil, "Dolby Vision configuration box")
        #endif

        // Dimmer text → MaxCLL follows the actual text light.
        var dim = Self.peakOverlay
        dim.glow = 0
        let low = try await metadata(dim)
        #expect(abs(low.cll - 203) <= 6, "MaxCLL \(low.cll) for text at reference white")
    }

    @Test("Text exceeds SDR white; SDR white maps to HLG 75% (203 nits)")
    func textPixelsAboveSDRWhite() async throws {
        let source = try await TestMedia.makeSDRVideo(withAudio: false)
        let output = TestMedia.temporaryURL("mov")
        try await VideoExporter.export(source: source, layers: [Self.peakOverlay], to: output)

        let frame = try await TestMedia.firstFrame(of: output)
        #expect(CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)

        // The source's white half, away from the text: reference white → HLG 75%.
        let white = TestMedia.luma10(frame, x: 24, y: 24)
        #expect(abs(white - Self.hlgReferenceWhiteY) <= 8, "SDR white should land at HLG 75%, got Y=\(white)")

        // The source's gray half stays below reference white (unchanged picture).
        let gray = TestMedia.luma10(frame, x: 616, y: 24)
        #expect(gray > 300 && gray < Self.hlgReferenceWhiteY - 100, "gray Y=\(gray)")

        // The text reaches the HLG peak, far above SDR white.
        let peak = TestMedia.maxLuma10(frame)
        #expect(peak > Self.hlgReferenceWhiteY + 150, "text Y=\(peak)")
        let plateau = TestMedia.plateauLuma10(frame, above: Self.hlgReferenceWhiteY + 100)
        #expect(abs(plateau - Self.hlgPeakY) <= 8, "4.93× should hit the 1000-nit peak, got Y=\(plateau)")

        // Decoded to linear light: text > 1.0 (SDR white), close to 4.93.
        let image = CIImage(cvPixelBuffer: frame)
        let maxLinear = TestMedia.maxComponent(image, in: image.extent)
        #expect(maxLinear > 4.0, "linear text value \(maxLinear)")
    }

    @Test("Brightness 1× keeps the text at SDR white")
    func oneXIsSDRWhite() async throws {
        let source = try await TestMedia.makeSDRVideo(withAudio: false)
        let output = TestMedia.temporaryURL("mov")
        // A big "I" over the gray half: its stem interior is flat, away from codec ringing at edges.
        let overlay = TextOverlay(text: "I", weight: .condensedBlack, brightness: 1,
                                  center: CGPoint(x: 0.75, y: 0.5), relativeSize: 0.6)
        try await VideoExporter.export(source: source, layers: [overlay], to: output)
        let frame = try await TestMedia.firstFrame(of: output)
        let stem = (-2...2).map { TestMedia.luma10(frame, x: 480 + $0, y: 170) }.sorted()[2]
        #expect(abs(stem - Self.hlgReferenceWhiteY) <= 6, "1× text Y=\(stem)")
    }

    @Test("HLG source keeps its levels")
    func hdrSourceUnchanged() async throws {
        let level: UInt16 = 900 // well above SDR white
        let source = try await TestMedia.makeHLGVideo(luma: level)
        let output = TestMedia.temporaryURL("mov")
        var overlay = Self.peakOverlay
        overlay.center = CGPoint(x: 0.5, y: 0.85)
        overlay.relativeSize = 0.1
        try await VideoExporter.export(source: source, layers: [overlay], to: output)

        let frame = try await TestMedia.firstFrame(of: output)
        let background = TestMedia.luma10(frame, x: 40, y: 40)
        #expect(abs(background - Int(level)) <= 6, "HLG background Y=\(background), source \(level)")
        #expect(TestMedia.maxLuma10(frame) >= Self.hlgPeakY - 12)
    }

    @Test("Portrait sources are exported upright")
    func portraitExport() async throws {
        // Re-wrap a landscape clip with a 90° preferred transform, like iPhone portrait video.
        let source = try await TestMedia.makeSDRVideo(withAudio: false)
        let asset = AVURLAsset(url: source)
        let composition = AVMutableComposition()
        let srcTrack = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let dst = try #require(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try dst.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: srcTrack, at: .zero)
        dst.preferredTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 360, ty: 0)
        let rotated = TestMedia.temporaryURL("mov")
        let session = try #require(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        try await session.export(to: rotated, as: .mov)

        let output = TestMedia.temporaryURL("mov")
        try await VideoExporter.export(source: rotated, layers: [Self.peakOverlay], to: output)
        let track = try #require(try await AVURLAsset(url: output).loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 360, height: 640))
        #expect(try await track.load(.preferredTransform) == .identity)

        // Rotated 90° clockwise, the source's white left half becomes the top half.
        let frame = try await TestMedia.firstFrame(of: output)
        #expect(abs(TestMedia.luma10(frame, x: 180, y: 20) - Self.hlgReferenceWhiteY) <= 8)
        #expect(TestMedia.luma10(frame, x: 180, y: 620) < Self.hlgReferenceWhiteY - 100)
    }

    @Test("Frame durations follow the source rate", arguments: [
        (Float(30), CMTime(value: 1, timescale: 30)),
        (Float(60), CMTime(value: 1, timescale: 60)),
        (Float(29.97), CMTime(value: 1001, timescale: 30000)),
        (Float(23.976), CMTime(value: 1001, timescale: 24000)),
    ])
    func frameDurations(nominal: Float, expected: CMTime) {
        #expect(VideoInfo.frameDuration(nominal: nominal, minimum: .invalid) == expected)
    }
}
