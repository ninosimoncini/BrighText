//
//  Snapping.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreGraphics
import Foundation

/// A magnet on one value: it grabs inside `engage` and lets go past `release`.
///
/// `release` is only slightly larger than `engage`, so the snap feels sticky without being
/// hard to leave, and the haptic doesn't stutter at the boundary.
nonisolated struct Magnet: Equatable, Sendable {
    let engage: Double
    let release: Double
    private(set) var target: Double?

    init(engage: Double, release: Double) {
        self.engage = engage
        self.release = release
    }

    var isEngaged: Bool { target != nil }

    /// Returns the (possibly snapped) value and whether the magnet just grabbed.
    mutating func apply(_ value: Double, nearest candidate: Double) -> (value: Double, didSnap: Bool) {
        if let current = target {
            if abs(value - current) <= release { return (current, false) }
            target = nil
        }
        if abs(value - candidate) <= engage {
            target = candidate
            return (candidate, true)
        }
        return (value, false)
    }

    mutating func reset() { target = nil }

    /// Starts engaged, silently, if the value already sits on the candidate — so picking up a
    /// centered text doesn't fire a haptic before it has moved.
    mutating func prime(_ value: Double, nearest candidate: Double) {
        target = abs(value - candidate) <= engage ? candidate : nil
    }
}

/// Snaps a text's center to the media's center lines while dragging.
nonisolated struct PositionSnapper: Equatable, Sendable {
    /// Distances in points on screen, so the feel is the same at any zoom or media size.
    static let engagePoints = 7.0
    static let releasePoints = 11.0

    private var x = Magnet(engage: engagePoints, release: releasePoints)
    private var y = Magnet(engage: engagePoints, release: releasePoints)

    var snappedX: Bool { x.isEngaged }
    var snappedY: Bool { y.isEngaged }

    /// - Parameters:
    ///   - center: Proposed center, normalized (0...1), top-left origin.
    ///   - canvasSize: Displayed media size in points.
    mutating func apply(_ center: CGPoint, canvasSize: CGSize) -> (center: CGPoint, didSnap: Bool) {
        let w = max(1, Double(canvasSize.width)), h = max(1, Double(canvasSize.height))
        let sx = x.apply(Double(center.x) * w, nearest: w / 2)
        let sy = y.apply(Double(center.y) * h, nearest: h / 2)
        return (CGPoint(x: sx.value / w, y: sy.value / h), sx.didSnap || sy.didSnap)
    }

    mutating func reset() {
        x.reset()
        y.reset()
    }

    mutating func prime(_ center: CGPoint, canvasSize: CGSize) {
        let w = max(1, Double(canvasSize.width)), h = max(1, Double(canvasSize.height))
        x.prime(Double(center.x) * w, nearest: w / 2)
        y.prime(Double(center.y) * h, nearest: h / 2)
    }
}

/// Snaps rotation to every 45° (0°, 45°, 90°, …, and negatives).
nonisolated struct AngleSnapper: Equatable, Sendable {
    static let step = Double.pi / 4
    static let engageDegrees = 4.0
    static let releaseDegrees = 6.0

    private var magnet = Magnet(engage: engageDegrees * .pi / 180, release: releaseDegrees * .pi / 180)

    var isSnapped: Bool { magnet.isEngaged }

    mutating func apply(_ radians: Double) -> (radians: Double, didSnap: Bool) {
        let nearest = (radians / Self.step).rounded() * Self.step
        let result = magnet.apply(radians, nearest: nearest)
        return (result.value, result.didSnap)
    }

    mutating func reset() { magnet.reset() }

    mutating func prime(_ radians: Double) {
        magnet.prime(radians, nearest: (radians / Self.step).rounded() * Self.step)
    }
}

/// Where a layer sits on screen, for hit testing and the selection outline.
nonisolated struct LayerFrame: Equatable, Sendable {
    /// Center in view points.
    let center: CGPoint
    /// Laid-out text block, unrotated, in points.
    let size: CGSize
    let rotation: Double

    init(layer: TextOverlay, mediaRect: CGRect) {
        center = CGPoint(x: mediaRect.minX + layer.center.x * mediaRect.width,
                         y: mediaRect.minY + layer.center.y * mediaRect.height)
        size = TextRenderer.textSize(for: layer, canvasSize: mediaRect.size)
        rotation = layer.rotation
    }

    /// Hit test in the layer's own rotated frame, with a margin so small text stays easy to grab.
    func contains(_ point: CGPoint, margin: CGFloat = 12, minimumSide: CGFloat = 44) -> Bool {
        let dx = Double(point.x - center.x), dy = Double(point.y - center.y)
        let c = cos(-rotation), s = sin(-rotation)
        let lx = dx * c - dy * s
        let ly = dx * s + dy * c
        let halfW = Double(max(size.width + 2 * margin, minimumSide)) / 2
        let halfH = Double(max(size.height + 2 * margin, minimumSide)) / 2
        return abs(lx) <= halfW && abs(ly) <= halfH
    }
}

extension Array where Element == TextOverlay {
    /// Topmost layer under `point`.
    nonisolated func hitLayer(at point: CGPoint, mediaRect: CGRect) -> TextOverlay.ID? {
        last { !$0.isEmpty && LayerFrame(layer: $0, mediaRect: mediaRect).contains(point) }?.id
    }
}
