//
//  HDR.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreGraphics
import CoreImage

/// Shared HDR constants and color spaces.
///
/// Brightness is expressed in Core Image's extended linear space where 1.0 is SDR /
/// reference white. Core Image maps that to HLG ≈ 0.75 (203 nits, BT.2408), and
/// 1000 / 203 ≈ 4.93 maps to the HLG peak (1.0 signal, 1000 nits).
nonisolated enum HDR {
    static let referenceWhiteNits: Double = 203
    static let peakNits: Double = 1000
    /// Linear multiplier that reaches the HLG peak: ~4.93×.
    static let maxBrightness: Double = peakNits / referenceWhiteNits

    static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    static let hlg = CGColorSpace(name: CGColorSpace.itur_2100_HLG)!
    static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
    static let extendedLinearDisplayP3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!

    /// Half-float, extended-linear context: values above 1.0 survive every step.
    static func makeContext(cacheIntermediates: Bool = true) -> CIContext {
        CIContext(options: [
            .workingColorSpace: workingSpace,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: cacheIntermediates,
            .name: "BrighText",
        ])
    }

    /// Context for one-off work (photo export, tests).
    static let sharedContext = makeContext()
}

/// The Glow slider: 0 = reference white (203 nits, HLG 75%), 100 = HLG peak (1000 nits).
///
/// Steps are even in HLG *signal*, which is close to how bright they look: the slider
/// position picks a signal between 0.75 and 1.0, and the HLG EOTF (inverse OETF, then the
/// 1.2 system gamma) turns it into light. The curve is pinned so 0 → 1× and 100 → peak.
nonisolated enum Glow {
    static let range: ClosedRange<Double> = 0...100
    static let defaultValue: Double = 64

    private static let a = 0.17883277, b = 0.28466892, c = 0.55991073
    private static let gamma = 1.2
    private static let referenceSignal = 0.75

    /// Display light (relative to the 1000-nit peak) for an HLG signal above 0.5.
    private static func light(signal s: Double) -> Double {
        pow((exp((s - c) / a) + b) / 12, gamma)
    }

    private static let referenceLight = light(signal: referenceSignal)
    /// ≈ 0.9992 with the published constants; normalizing by it makes 100 land exactly on the peak.
    private static let peakLight = light(signal: 1)

    /// Linear multiplier over reference white for a slider value.
    static func brightness(for glow: Double) -> Double {
        let g = glow.clamped(to: range) / 100
        let s = referenceSignal + (1 - referenceSignal) * g
        let t = (light(signal: s) - referenceLight) / (peakLight - referenceLight)
        return 1 + (HDR.maxBrightness - 1) * t
    }

    /// Slider value for a linear multiplier (inverse of ``brightness(for:)``).
    static func value(for brightness: Double) -> Double {
        let t = ((brightness - 1) / (HDR.maxBrightness - 1)).clamped(to: 0...1)
        let l = referenceLight + t * (peakLight - referenceLight)
        let s = a * log(12 * pow(l, 1 / gamma) - b) + c
        return ((s - referenceSignal) / (1 - referenceSignal) * 100).clamped(to: range)
    }
}

extension Comparable {
    nonisolated func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
