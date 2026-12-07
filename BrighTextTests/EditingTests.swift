//
//  EditingTests.swift
//  BrighTextTests
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreGraphics
import Foundation
import Testing
@testable import BrighText

@Suite("Snapping")
struct SnappingTests {
    static let canvas = CGSize(width: 400, height: 800)

    @Test("Snaps to the center lines within a few points, and releases just past them")
    func positionMagnet() {
        var snapper = PositionSnapper()
        // 5 pt right of the vertical center line: grabbed, haptic.
        var r = snapper.apply(CGPoint(x: 205.0 / 400, y: 0.3), canvasSize: Self.canvas)
        #expect(r.center.x == 0.5 && r.didSnap && snapper.snappedX && !snapper.snappedY)
        // Still inside the release distance: stays put, no repeated haptic.
        r = snapper.apply(CGPoint(x: 209.0 / 400, y: 0.3), canvasSize: Self.canvas)
        #expect(r.center.x == 0.5 && !r.didSnap)
        // Pulled out past 11 pt: free again.
        r = snapper.apply(CGPoint(x: 213.0 / 400, y: 0.3), canvasSize: Self.canvas)
        #expect(abs(r.center.x - 213.0 / 400) < 1e-9 && !snapper.snappedX)
        // Horizontal center line.
        r = snapper.apply(CGPoint(x: 0.1, y: 396.0 / 800), canvasSize: Self.canvas)
        #expect(r.center.y == 0.5 && r.didSnap && snapper.snappedY)
    }

    @Test("Far from the center lines nothing snaps")
    func noOtherSnapping() {
        var snapper = PositionSnapper()
        for x in stride(from: 0.0, through: 1.0, by: 0.05) where abs(x - 0.5) * 400 > 7 {
            let r = snapper.apply(CGPoint(x: x, y: 0.2), canvasSize: Self.canvas)
            #expect(!r.didSnap && abs(r.center.x - x) < 1e-9)
        }
    }

    @Test("Priming at center doesn't fire a haptic")
    func primedStart() {
        var snapper = PositionSnapper()
        snapper.prime(CGPoint(x: 0.5, y: 0.5), canvasSize: Self.canvas)
        let r = snapper.apply(CGPoint(x: 0.505, y: 0.5), canvasSize: Self.canvas)
        #expect(!r.didSnap && r.center == CGPoint(x: 0.5, y: 0.5))
    }

    @Test("Rotation snaps every 45°", arguments: [0.0, 45, 90, 135, 180, -45, -90, 270, 360])
    func angleSnap(degrees: Double) {
        var snapper = AngleSnapper()
        let r = snapper.apply((degrees + 3) * .pi / 180)
        #expect(r.didSnap)
        #expect(abs(r.radians - degrees * .pi / 180) < 1e-9)
    }

    @Test("Rotation releases past the threshold and stays free between steps")
    func angleRelease() {
        var snapper = AngleSnapper()
        _ = snapper.apply(2 * .pi / 180)
        #expect(snapper.isSnapped)
        let held = snapper.apply(5.5 * .pi / 180)
        #expect(held.radians == 0)
        let free = snapper.apply(7 * .pi / 180)
        #expect(abs(free.radians - 7 * .pi / 180) < 1e-9 && !snapper.isSnapped)
        let between = snapper.apply(22 * .pi / 180)
        #expect(!between.didSnap && abs(between.radians - 22 * .pi / 180) < 1e-9)
    }
}

@Suite("Selection")
struct SelectionTests {
    static let media = CGRect(x: 0, y: 100, width: 400, height: 600)

    @Test("Tap hits the topmost layer, empty space hits nothing")
    func hitTesting() {
        let a = TextOverlay(text: "Alpha", center: CGPoint(x: 0.5, y: 0.5), relativeSize: 0.1)
        let b = TextOverlay(text: "Beta", center: CGPoint(x: 0.5, y: 0.5), relativeSize: 0.1)
        let c = TextOverlay(text: "Gamma", center: CGPoint(x: 0.5, y: 0.1), relativeSize: 0.1)
        let layers = [a, b, c]
        #expect(layers.hitLayer(at: CGPoint(x: 200, y: 400), mediaRect: Self.media) == b.id)
        #expect(layers.hitLayer(at: CGPoint(x: 200, y: 160), mediaRect: Self.media) == c.id)
        #expect(layers.hitLayer(at: CGPoint(x: 30, y: 650), mediaRect: Self.media) == nil)
    }

    @Test("Hit testing follows rotation")
    func rotatedHit() {
        var layer = TextOverlay(text: "WIDE TEXT", center: CGPoint(x: 0.5, y: 0.5), relativeSize: 0.08)
        let far = CGPoint(x: 200, y: 400 + 70) // below center, outside the upright box
        #expect([layer].hitLayer(at: far, mediaRect: Self.media) == nil)
        layer.rotation = .pi / 2 // now vertical
        #expect([layer].hitLayer(at: far, mediaRect: Self.media) == layer.id)
    }

    @Test("Model selection, add and delete")
    @MainActor
    func modelLayers() {
        let model = EditorModel()
        model.layers = [TextOverlay(text: "One")]
        model.select(model.layers[0].id)
        model.addLayer()
        #expect(model.layers.count == 2)
        #expect(model.selectedID == model.layers[1].id)
        #expect(model.layers[1].center != model.layers[0].center)
        // Leaving an empty new layer drops it.
        model.select(model.layers[0].id)
        #expect(model.layers.count == 1)
        model.deleteSelected()
        #expect(model.layers.isEmpty && model.selectedID == nil)
    }
}

@Suite("Branding")
struct BrandingTests {
    @Test("Name, bundle ID and copyright")
    func infoPlist() {
        let info = Bundle.main.infoDictionary ?? [:]
        #expect(info["CFBundleDisplayName"] as? String == "BrighText")
        #expect(info["CFBundleName"] as? String == "BrighText")
        #expect(Bundle.main.bundleIdentifier == "com.nino.brightext")
        #expect(info["NSHumanReadableCopyright"] as? String == "© 2026 Nino")
    }
}
