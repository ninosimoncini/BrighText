//
//  TestMedia.swift
//  BrighTextTests
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import Testing
import VideoToolbox
@testable import BrighText

/// Synthetic media for tests, written with known pixel values and color tags.
enum TestMedia {
    static func temporaryURL(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("brightext-test-\(UUID().uuidString)")
            .appendingPathExtension(ext)
    }

    /// 8-bit BT.709 H.264 clip: left half video-range white (Y=235), right half gray (Y=126),
    /// plus a mono AAC track.
    static func makeSDRVideo(width: Int = 640, height: Int = 360, fps: Int32 = 30, frames: Int = 30,
                             withAudio: Bool = true) async throws -> URL {
        let url = temporaryURL("mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        writer.add(video)

        var audio: AVAssetWriterInput?
        if withAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
            ])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audio = input
        }

        #expect(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)

        let sampleRate = 44_100
        let audioChunk = 1024
        let totalAudioFrames = sampleRate * frames / Int(fps)
        var audioCursor = 0
        for i in 0..<frames {
            let buffer = try makeBuffer(width: width, height: height, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) { x, _ in
                x < width / 2 ? 235 : 126
            } chroma: { 128 }
            tag709(buffer)
            try await waitUntilReady(video)
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))

            // Interleave audio up to this video time.
            if let audio {
                let target = min(totalAudioFrames, (i + 1) * sampleRate / Int(fps))
                while audioCursor < target {
                    let count = min(audioChunk, totalAudioFrames - audioCursor)
                    try await waitUntilReady(audio)
                    audio.append(try makeAudioSample(start: audioCursor, count: count, sampleRate: sampleRate))
                    audioCursor += count
                }
            }
        }
        video.markAsFinished()
        audio?.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed, "\(String(describing: writer.error))")
        return url
    }

    /// 10-bit HLG / BT.2020 HEVC clip filled with one luma code (neutral chroma).
    static func makeHLGVideo(width: Int = 640, height: Int = 360, fps: Int32 = 30, frames: Int = 15,
                             luma: UInt16) async throws -> URL {
        let url = temporaryURL("mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
            ],
        ])
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        writer.add(video)
        #expect(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        for i in 0..<frames {
            let buffer = try makeBuffer(width: width, height: height, format: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange) { _, _ in
                Int(luma)
            } chroma: { 512 }
            TextVideoCompositor.tagHLG(buffer)
            try await waitUntilReady(video)
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
        }
        video.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed, "\(String(describing: writer.error))")
        return url
    }

    // MARK: Reading back

    /// Decodes the first frame at native bit depth (no conversion).
    static func firstFrame(of url: URL, pixelFormat: OSType = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange) async throws -> CVPixelBuffer {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
        ])
        reader.add(output)
        #expect(reader.startReading())
        let sample = try #require(output.copyNextSampleBuffer())
        let buffer = try #require(CMSampleBufferGetImageBuffer(sample))
        reader.cancelReading()
        return buffer
    }

    /// 10-bit luma code of an x420 buffer at (x, y), y measured from the top.
    static func luma10(_ buffer: CVPixelBuffer, x: Int, y: Int) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!
        let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let value = base.advanced(by: y * row).assumingMemoryBound(to: UInt16.self)[x]
        return Int(value >> 6)
    }

    static func maxLuma10(_ buffer: CVPixelBuffer) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!
        let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        var best = 0
        for y in 0..<CVPixelBufferGetHeightOfPlane(buffer, 0) {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt16.self)
            for x in 0..<CVPixelBufferGetWidthOfPlane(buffer, 0) { best = max(best, Int(line[x] >> 6)) }
        }
        return best
    }

    /// The flat level inside bright glyphs: the most common luma among pixels above
    /// `threshold`. Unlike the maximum it ignores encoder ringing at glyph edges.
    static func plateauLuma10(_ buffer: CVPixelBuffer, above threshold: Int) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!
        let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        var counts = [Int](repeating: 0, count: 1024)
        for y in 0..<CVPixelBufferGetHeightOfPlane(buffer, 0) {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt16.self)
            for x in 0..<CVPixelBufferGetWidthOfPlane(buffer, 0) {
                let v = Int(line[x] >> 6)
                if v > threshold { counts[v] += 1 }
            }
        }
        return counts.indices.max { counts[$0] < counts[$1] } ?? 0
    }

    /// Renders `image` (or a region) to linear float RGBA in the working space.
    static func linearPixels(_ image: CIImage, in rect: CGRect) -> [Float] {
        let w = Int(rect.width), h = Int(rect.height)
        var pixels = [Float](repeating: 0, count: w * h * 4)
        HDR.sharedContext.render(image, toBitmap: &pixels, rowBytes: w * 16, bounds: rect,
                                 format: .RGBAf, colorSpace: HDR.workingSpace)
        return pixels
    }

    static func maxComponent(_ image: CIImage, in rect: CGRect) -> Float {
        linearPixels(image, in: rect).enumerated().filter { $0.offset % 4 != 3 }.map(\.element).max() ?? 0
    }

    /// Average linear RGB over a small region.
    static func meanRGB(_ image: CIImage, in rect: CGRect) -> (Float, Float, Float) {
        let p = linearPixels(image, in: rect)
        let n = Float(p.count / 4)
        var r: Float = 0, g: Float = 0, b: Float = 0
        for i in stride(from: 0, to: p.count, by: 4) { r += p[i]; g += p[i + 1]; b += p[i + 2] }
        return (r / n, g / n, b / n)
    }

    /// HEVC decoder configuration record ('hvcC') of a video track.
    static func hvcC(_ format: CMFormatDescription) -> Data? {
        let atoms = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        return atoms?["hvcC"] as? Data
    }

    // MARK: Private

    private static func waitUntilReady(_ input: AVAssetWriterInput) async throws {
        var spins = 0
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(for: .milliseconds(2))
            spins += 1
            if spins > 5000 { throw CocoaError(.featureUnsupported) }
        }
    }

    private static func makeBuffer(width: Int, height: Int, format: OSType,
                                   luma: (Int, Int) -> Int, chroma: () -> Int) throws -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        let buffer = try #require(out)
        let tenBit = format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for plane in 0..<2 {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!
            let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
            let pw = CVPixelBufferGetWidthOfPlane(buffer, plane)
            let ph = CVPixelBufferGetHeightOfPlane(buffer, plane)
            for y in 0..<ph {
                for x in 0..<(plane == 0 ? pw : pw * 2) {
                    let v = plane == 0 ? luma(x, y) : chroma()
                    if tenBit {
                        base.advanced(by: y * row).assumingMemoryBound(to: UInt16.self)[x] = UInt16(v) << 6
                    } else {
                        base.advanced(by: y * row).assumingMemoryBound(to: UInt8.self)[x] = UInt8(v)
                    }
                }
            }
        }
        return buffer
    }

    private static func tag709(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }

    /// A 440 Hz tone, 16-bit mono PCM.
    private static func makeAudioSample(start: Int, count: Int, sampleRate: Int) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
            mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                       formatDescriptionOut: &format)
        var samples = (0..<count).map { i -> Int16 in
            Int16(sin(Double(start + i) * 2 * .pi * 440 / Double(sampleRate)) * 8000)
        }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 2,
                                           blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                           dataLength: count * 2, flags: kCMBlockBufferAssureMemoryNowFlag,
                                           blockBufferOut: &block)
        let blockBuffer = try #require(block)
        samples.withUnsafeMutableBytes { raw in
            _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: blockBuffer,
                                              offsetIntoDestination: 0, dataLength: count * 2)
        }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: blockBuffer, formatDescription: try #require(format),
            sampleCount: count, presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &sample)
        return try #require(sample)
    }
}
