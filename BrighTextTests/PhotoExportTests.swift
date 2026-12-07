//
//  PhotoExportTests.swift
//  BrighTextTests
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreImage
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import BrighText

/// The iOS Simulator writes gain maps but does not apply them when decoding,
/// so round-trip HDR decode checks only run where decoding works (devices, macOS).
enum GainMapDecoding {
    static let isSupported: Bool = {
        let rect = CGRect(x: 0, y: 0, width: 16, height: 16)
        let hdr = CIImage(color: CIColor(red: 3, green: 3, blue: 3, colorSpace: HDR.workingSpace)!).cropped(to: rect)
        let sdr = CIImage(color: CIColor(red: 1, green: 1, blue: 1, colorSpace: HDR.workingSpace)!).cropped(to: rect)
        guard let data = HDR.sharedContext.heifRepresentation(of: sdr, format: .RGBA8, colorSpace: HDR.displayP3,
                                                              options: [.hdrImage: hdr]),
              let decoded = CIImage(data: data, options: [.expandToHDR: true]) else { return false }
        return TestMedia.maxComponent(decoded, in: rect) > 2
    }()
}

@Suite("Photo export")
struct PhotoExportTests {
    static let canvas = CGRect(x: 0, y: 0, width: 800, height: 600)

    /// Left half white, right half 18% gray (linear), SDR.
    static func sdrSource() throws -> PhotoSource {
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1, colorSpace: HDR.workingSpace)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 400, height: 600))
        let gray = CIImage(color: CIColor(red: 0.18, green: 0.18, blue: 0.18, colorSpace: HDR.workingSpace)!)
            .cropped(to: canvas)
        return try PhotoSource(image: white.composited(over: gray))
    }

    static let overlay = TextOverlay(text: "GLOW", weight: .condensedBlack, brightness: HDR.maxBrightness,
                                     center: CGPoint(x: 0.5, y: 0.5), relativeSize: 0.3)
    /// Regions away from the centered text (CI coordinates, y-up).
    static let whiteProbe = CGRect(x: 20, y: 20, width: 16, height: 16)
    static let grayProbe = CGRect(x: 760, y: 20, width: 16, height: 16)
    static let textRegion = CGRect(x: 150, y: 200, width: 500, height: 200)

    @Test("HEIC carries an ISO gain map and an SDR primary")
    func gainMapPresent() async throws {
        let data = try await PhotoExporter.heicData(for: Self.sdrSource(), layers: [Self.overlay])
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.heic.identifier)
        #expect(CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil,
                "ISO 21496-1 gain map missing")
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(props[kCGImagePropertyPixelWidth] as? Int == 800)
        #expect(props[kCGImagePropertyPixelHeight] as? Int == 600)
    }

    @Test("Gain map boosts only the text")
    func gainMapContent() async throws {
        let data = try await PhotoExporter.heicData(for: Self.sdrSource(), layers: [Self.overlay])
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let info = try #require(CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) as? [CFString: Any])
        let pixels = try #require(info[kCGImageAuxiliaryDataInfoData] as? Data)
        let desc = try #require(info[kCGImageAuxiliaryDataInfoDataDescription] as? [String: Any])
        let width = try #require(desc["Width"] as? Int)
        let height = try #require(desc["Height"] as? Int)
        let rowBytes = try #require(desc["BytesPerRow"] as? Int)
        #expect(width > 0 && height > 0)
        let bytesPerPixel = rowBytes / width
        // First channel of each pixel; rows top to bottom.
        func gain(_ fx: Double, _ fy: Double) -> UInt8 {
            pixels[Int(fy * Double(height - 1)) * rowBytes + Int(fx * Double(width - 1)) * bytesPerPixel]
        }
        var textMax: UInt8 = 0
        for y in 0..<height { for x in 0..<width {
            textMax = max(textMax, pixels[y * rowBytes + x * bytesPerPixel])
        } }
        #expect(textMax > 200, "text gain \(textMax)")
        for (fx, fy) in [(0.03, 0.03), (0.97, 0.03), (0.03, 0.97), (0.97, 0.97)] {
            #expect(gain(fx, fy) < 8, "background gain at \(fx),\(fy): \(gain(fx, fy))")
        }
    }

    @Test("Renditions: HDR text at full brightness, SDR text at white, original untouched")
    func renditionValues() throws {
        let photo = try Self.sdrSource()
        let (sdr, hdr) = PhotoExporter.renditions(for: photo, layers: [Self.overlay])
        #expect(abs(TestMedia.maxComponent(hdr, in: Self.textRegion) - Float(HDR.maxBrightness)) < 0.02)
        #expect(abs(TestMedia.maxComponent(sdr, in: Self.textRegion) - 1) < 0.002)
        for image in [sdr, hdr] {
            #expect(abs(TestMedia.meanRGB(image, in: Self.whiteProbe).1 - 1) < 0.001)
            #expect(abs(TestMedia.meanRGB(image, in: Self.grayProbe).1 - 0.18) < 0.001)
        }
    }

    @Test("Decoded HDR: text above SDR white, original unchanged", .enabled(if: GainMapDecoding.isSupported))
    func hdrRendition() async throws {
        let data = try await PhotoExporter.heicData(for: Self.sdrSource(), layers: [Self.overlay])
        let hdr = try #require(CIImage(data: data, options: [.expandToHDR: true]))
        #expect(hdr.contentHeadroom > 3, "headroom \(hdr.contentHeadroom)")

        let textPeak = TestMedia.maxComponent(hdr, in: Self.textRegion)
        #expect(textPeak > 3.5, "text should be HDR-bright, got \(textPeak)")

        let white = TestMedia.meanRGB(hdr, in: Self.whiteProbe)
        #expect(abs(white.0 - 1) < 0.04 && abs(white.1 - 1) < 0.04 && abs(white.2 - 1) < 0.04,
                "SDR white must stay at reference white: \(white)")
        let gray = TestMedia.meanRGB(hdr, in: Self.grayProbe)
        #expect(abs(gray.1 - 0.18) < 0.02, "gray drifted: \(gray)")
    }

    @Test("Decoded SDR fallback: text at SDR white, original unchanged")
    func sdrFallback() async throws {
        let data = try await PhotoExporter.heicData(for: Self.sdrSource(), layers: [Self.overlay])
        let sdr = try #require(CIImage(data: data))
        let textPeak = TestMedia.maxComponent(sdr, in: Self.textRegion)
        #expect(textPeak <= 1.01 && textPeak > 0.95, "SDR text \(textPeak)")
        let gray = TestMedia.meanRGB(sdr, in: Self.grayProbe)
        #expect(abs(gray.1 - 0.18) < 0.02, "gray drifted: \(gray)")
    }

    @Test("HDR (gain-map) source keeps its highlight levels", .enabled(if: GainMapDecoding.isSupported))
    func hdrSourcePreserved() async throws {
        // A gain-map photo with a 4.0× highlight square on the left.
        let bg = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3, colorSpace: HDR.workingSpace)!).cropped(to: Self.canvas)
        let hot = CIImage(color: CIColor(red: 4, green: 4, blue: 4, colorSpace: HDR.workingSpace)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
        let hdrIn = hot.composited(over: bg)
        let sdrIn = hot.applyingFilter("CIColorClamp").composited(over: bg)
        let inputData = try #require(HDR.sharedContext.heifRepresentation(
            of: sdrIn, format: .RGBA8, colorSpace: HDR.displayP3, options: [.hdrImage: hdrIn]))

        let photo = try PhotoSource(data: inputData)
        #expect(photo.isHDR, "source headroom \(photo.headroom)")
        var overlay = Self.overlay
        overlay.center = CGPoint(x: 0.6, y: 0.5)
        let data = try await PhotoExporter.heicData(for: photo, layers: [overlay])
        let out = try #require(CIImage(data: data, options: [.expandToHDR: true]))

        let highlight = TestMedia.meanRGB(out, in: CGRect(x: 30, y: 30, width: 20, height: 20))
        #expect(abs(highlight.1 - 4) < 0.35, "source highlight \(highlight)")
        let midtone = TestMedia.meanRGB(out, in: CGRect(x: 760, y: 560, width: 16, height: 16))
        #expect(abs(midtone.1 - 0.3) < 0.03, "midtone \(midtone)")
        #expect(TestMedia.maxComponent(out, in: CGRect(x: 250, y: 200, width: 500, height: 200)) > 3.5)
    }

    @Test("SDR JPEG decodes as SDR")
    func sdrDetection() throws {
        let image = try Self.sdrSource().image
        let jpeg = try #require(HDR.sharedContext.jpegRepresentation(of: image, colorSpace: HDR.displayP3))
        let photo = try PhotoSource(data: jpeg)
        #expect(!photo.isHDR)
        #expect(photo.size == CGSize(width: 800, height: 600))
    }
}

@Suite("Layers in exports")
struct LayerExportTests {
    @Test("Every layer is exported; rotation is applied")
    func multipleLayers() throws {
        let photo = try PhotoExportTests.sdrSource()
        let top = TextOverlay(text: "I", weight: .condensedBlack, brightness: 4,
                              center: CGPoint(x: 0.25, y: 0.2), relativeSize: 0.3)
        let bottom = TextOverlay(text: "I", weight: .condensedBlack, brightness: 2,
                                 center: CGPoint(x: 0.75, y: 0.8), relativeSize: 0.3, rotation: .pi / 2)
        let (sdr, hdr) = PhotoExporter.renditions(for: photo, layers: [top, bottom])
        // Top layer sits at x = 200, y = 480 (CI, y-up); bottom at x = 600, y = 120.
        #expect(abs(TestMedia.meanRGB(hdr, in: CGRect(x: 198, y: 478, width: 4, height: 4)).1 - 4) < 0.05)
        #expect(abs(TestMedia.meanRGB(hdr, in: CGRect(x: 598, y: 118, width: 4, height: 4)).1 - 2) < 0.05)
        #expect(abs(TestMedia.meanRGB(sdr, in: CGRect(x: 598, y: 118, width: 4, height: 4)).1 - 1) < 0.01)
        // Rotated 90°: the "I" lies horizontal, so 50 px left of its center is still text…
        #expect(TestMedia.meanRGB(hdr, in: CGRect(x: 548, y: 118, width: 4, height: 4)).1 > 1.9)
        // …while 50 px above it is background gray.
        #expect(abs(TestMedia.meanRGB(hdr, in: CGRect(x: 598, y: 168, width: 4, height: 4)).1 - 0.18) < 0.01)
    }

    @Test("Exports contain only the text, no selection outline")
    func noSelectionArtifacts() throws {
        // The outline is a SwiftUI view; exports take only the layers. Rendering the same
        // layers must leave everything outside the glyphs untouched.
        let photo = try PhotoExportTests.sdrSource()
        let layer = TextOverlay(text: "GLOW", weight: .bold, brightness: 3, relativeSize: 0.2)
        let (_, hdr) = PhotoExporter.renditions(for: photo, layers: [layer])
        let box = LayerFrame(layer: layer, mediaRect: CGRect(x: 0, y: 0, width: 800, height: 600))
        // Just outside the text block, where an outline would be drawn, the image is the original.
        let outlineY = 600 - (box.center.y - box.size.height / 2 - 8)
        let sample = TestMedia.meanRGB(hdr, in: CGRect(x: 600, y: outlineY - 1, width: 2, height: 2))
        #expect(abs(sample.1 - 0.18) < 0.001)
    }
}
