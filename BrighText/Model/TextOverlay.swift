//
//  TextOverlay.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreGraphics
import Foundation

/// A color as extended-linear sRGB components (the Core Image working space).
nonisolated struct LinearColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let white = LinearColor(red: 1, green: 1, blue: 1)

    /// Builds a color from gamma-encoded sRGB components (0...1).
    init(sRGBRed r: Double, green g: Double, blue b: Double) {
        self.init(red: Self.linearize(r), green: Self.linearize(g), blue: Self.linearize(b))
    }

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    func scaled(by factor: Double) -> LinearColor {
        LinearColor(red: red * factor, green: green * factor, blue: blue * factor)
    }

    private static func linearize(_ v: Double) -> Double {
        let a = abs(v)
        let l = a <= 0.04045 ? a / 12.92 : pow((a + 0.055) / 1.055, 2.4)
        return v < 0 ? -l : l
    }
}

/// Everything needed to draw the text, independent of output resolution.
nonisolated struct TextOverlay: Equatable, Identifiable, Sendable {
    var id = UUID()
    var text: String = "Glow"
    var weight: HelveticaWeight = .bold
    var italic: Bool = false
    var color: LinearColor = .white
    /// Multiplier over SDR reference white: 1 = 203 nits, ``HDR/maxBrightness`` = 1000 nits.
    /// The Glow slider edits it through ``glow``.
    var brightness: Double = Glow.brightness(for: Glow.defaultValue)
    /// Center of the text block, normalized to the media frame, origin top-left.
    var center: CGPoint = CGPoint(x: 0.5, y: 0.5)
    /// Layout font size (the Size slider), as a fraction of the media's shorter side.
    /// Together with the wrap width it decides how many words fit on each line.
    var relativeSize: Double = 0.12
    /// Rotation about the center in radians, clockwise on screen (SwiftUI convention).
    var rotation: Double = 0
    /// Media width divided by its shorter side. Sets the wrap width, and is stored rather
    /// than measured so the preview and the full-resolution export break lines identically.
    var mediaAspect: Double = 1
    /// Uniform scale of the laid-out block (pinch), like resizing a picture: line breaks
    /// stay exactly the same, and glyphs are re-rendered at the new size so they stay crisp.
    var scale: Double = 1

    static let sizeRange: ClosedRange<Double> = 0.02...0.6
    static let scaleRange: ClosedRange<Double> = 0.1...8
    /// Rendered size limits (relative to the shorter side), whatever the slider and pinch say.
    static let renderedSizeRange: ClosedRange<Double> = 0.008...1.2
    static let brightnessRange: ClosedRange<Double> = 1...HDR.maxBrightness
    /// Lines wrap inside this fraction of the media width.
    static let wrapFraction: Double = 0.85

    /// Glow slider value, 0...100 (see ``Glow``).
    var glow: Double {
        get { Glow.value(for: brightness) }
        set { brightness = Glow.brightness(for: newValue) }
    }

    /// Size slider position, 0...1, logarithmic over ``sizeRange`` so it feels even.
    var sizeSliderValue: Double {
        get {
            let lo = log(Self.sizeRange.lowerBound), hi = log(Self.sizeRange.upperBound)
            return ((log(relativeSize) - lo) / (hi - lo)).clamped(to: 0...1)
        }
        set {
            let lo = log(Self.sizeRange.lowerBound), hi = log(Self.sizeRange.upperBound)
            relativeSize = exp(lo + newValue.clamped(to: 0...1) * (hi - lo)).clamped(to: Self.sizeRange)
        }
    }

    static func aspect(of size: CGSize) -> Double {
        guard size.width > 0, size.height > 0 else { return 1 }
        return Double(size.width / min(size.width, size.height))
    }

    var fontName: String { weight.postScriptName(italic: italic) }

    var nits: Double { brightness * HDR.referenceWhiteNits }

    /// Rendered font size: layout size × pinch scale.
    func fontSize(for canvasSize: CGSize) -> CGFloat {
        max(1, CGFloat(relativeSize * scale) * min(canvasSize.width, canvasSize.height))
    }

    /// A pinch scale kept inside both the scale and rendered-size limits.
    func clampedScale(_ proposed: Double) -> Double {
        let rendered = (relativeSize * proposed).clamped(to: Self.renderedSizeRange)
        return (rendered / relativeSize).clamped(to: Self.scaleRange)
    }

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
