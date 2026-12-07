//
//  RenderingTests.swift
//  BrighTextTests
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import AVFoundation
import CoreImage
import Testing
@testable import BrighText

@Suite("Text rendering")
struct RenderingTests {
    static let canvas = CGSize(width: 600, height: 400)

    @Test("Text pixels scale with brightness and exceed SDR white", arguments: [1.0, 2.0, HDR.maxBrightness])
    func textBrightness(brightness: Double) throws {
        let overlay = TextOverlay(text: "Glow", weight: .bold, brightness: brightness, relativeSize: 0.4)
        let image = try #require(TextRenderer.overlayImage(for: overlay, canvasSize: Self.canvas))
        let peak = TestMedia.maxComponent(image, in: CGRect(origin: .zero, size: Self.canvas))
        #expect(abs(Double(peak) - brightness) < 0.02, "peak \(peak) for \(brightness)×")
        if brightness > 1 { #expect(peak > 1) }
    }

    @Test("Color is applied in linear light")
    func colorTint() throws {
        let red = LinearColor(sRGBRed: 1, green: 0.5, blue: 0)
        #expect(abs(red.green - 0.214) < 0.002)
        let overlay = TextOverlay(text: "I", weight: .condensedBlack, color: red, brightness: 3, relativeSize: 0.8)
        let image = try #require(TextRenderer.overlayImage(for: overlay, canvasSize: Self.canvas))
        let center = TestMedia.meanRGB(image, in: CGRect(x: 298, y: 198, width: 4, height: 4))
        #expect(abs(center.0 - 3) < 0.02)
        #expect(abs(Double(center.1) - 0.214 * 3) < 0.02)
        #expect(abs(center.2) < 0.01)
    }

    @Test("Peak brightness encodes to the HLG peak; 1× to HLG 75%")
    func hlgMapping() {
        func hlgSignal(_ v: Double) -> Float {
            let img = CIImage(color: CIColor(red: v, green: v, blue: v, colorSpace: HDR.workingSpace)!)
                .cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
            var px = [Float](repeating: 0, count: 4)
            HDR.sharedContext.render(img, toBitmap: &px, rowBytes: 16, bounds: img.extent, format: .RGBAf, colorSpace: HDR.hlg)
            return px[0]
        }
        #expect(abs(hlgSignal(1) - 0.75) < 0.005)
        #expect(abs(hlgSignal(HDR.maxBrightness) - 1) < 0.002)
        #expect(abs(HDR.maxBrightness * HDR.referenceWhiteNits - 1000) < 0.01)
    }

    @Test("Position is normalized with a top-left origin")
    func placement() throws {
        let overlay = TextOverlay(text: "I", weight: .condensedBlack, brightness: 2,
                                  center: CGPoint(x: 0.25, y: 0.25), relativeSize: 0.2)
        let image = try #require(TextRenderer.overlayImage(for: overlay, canvasSize: Self.canvas))
        // Top-left quadrant in UI terms is x < 300, y > 200 in Core Image's y-up space.
        #expect(abs(image.extent.midX - 150) <= 1)
        #expect(abs(image.extent.midY - 300) <= 1)
    }

    @Test("Empty text renders nothing")
    func emptyText() {
        let overlay = TextOverlay(text: "  \n", brightness: 2)
        #expect(TextRenderer.overlayImage(for: overlay, canvasSize: Self.canvas) == nil)
    }

    @Test("Portrait geometry maps encoded frames upright")
    func portraitGeometry() {
        let geometry = VideoGeometry(naturalSize: CGSize(width: 1920, height: 1080),
                                     preferredTransform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0))
        #expect(geometry.renderSize == CGSize(width: 1080, height: 1920))
        // Encoded top-left (CI: 0,1080) is displayed top-right (CI: 1080,1920).
        let p = CGPoint(x: 0, y: 1080).applying(geometry.ciTransform)
        #expect(abs(p.x - 1080) < 0.001 && abs(p.y - 1920) < 0.001)
        let extent = CGRect(x: 0, y: 0, width: 1920, height: 1080).applying(geometry.ciTransform)
        #expect(extent.integral == CGRect(x: 0, y: 0, width: 1080, height: 1920))
    }
}

@Suite("Helvetica Neue")
struct FontTests {
    @Test("Every listed weight and italic is installed")
    func allFacesInstalled() {
        #expect(HelveticaWeight.installed.count == 8)
        for weight in HelveticaWeight.allCases {
            #expect(HelveticaWeight.isInstalled(weight.uprightName), "\(weight.uprightName)")
            if let italic = weight.italicName {
                #expect(HelveticaWeight.isInstalled(italic), "\(italic)")
            }
        }
        #expect(!HelveticaWeight.isInstalled("HelveticaNeue-DoesNotExist"))
    }

    @Test("Italic falls back to upright for condensed weights")
    func italicFallback() {
        #expect(HelveticaWeight.condensedBlack.postScriptName(italic: true) == "HelveticaNeue-CondensedBlack")
        #expect(HelveticaWeight.thin.postScriptName(italic: true) == "HelveticaNeue-ThinItalic")
        #expect(HelveticaWeight.regular.postScriptName(italic: false) == "HelveticaNeue")
    }
}

@Suite("Live preview")
@MainActor
struct PreviewTests {
    @Test("Preview frames of an HLG clip keep HDR levels")
    func previewKeepsHDR() async throws {
        let url = try await Task.detached { try await TestMedia.makeHLGVideo(frames: 30, luma: 900) }.value
        let (info, _) = try await VideoInfo.load(AVURLAsset(url: url))
        #expect(info.isHDR)
        let playback = VideoPlayback(url: url, info: info)
        playback.player.isMuted = true
        playback.play()
        var frame: CIImage?
        for _ in 0..<300 where frame == nil {
            try await Task.sleep(for: .milliseconds(20))
            frame = playback.currentFrame()
        }
        playback.pause()
        let image = try #require(frame, "no preview frame")
        let mean = TestMedia.meanRGB(image, in: CGRect(x: 100, y: 100, width: 8, height: 8))
        // HLG Y=900 → signal ≈ 0.95 → ≈ 4× reference white. A tone-mapped SDR frame would be ≤ 1.
        #expect(mean.1 > 2.5, "preview frame was not HDR: \(mean)")
    }
}
