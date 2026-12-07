//
//  HelveticaFace.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreText
import Foundation

/// Every Helvetica Neue weight that ships with iOS. Nothing is bundled.
nonisolated enum HelveticaWeight: String, CaseIterable, Identifiable, Sendable {
    case ultraLight, thin, light, regular, medium, bold, condensedBold, condensedBlack

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ultraLight: "UltraLight"
        case .thin: "Thin"
        case .light: "Light"
        case .regular: "Regular"
        case .medium: "Medium"
        case .bold: "Bold"
        case .condensedBold: "Condensed Bold"
        case .condensedBlack: "Condensed Black"
        }
    }

    /// PostScript name of the upright face.
    var uprightName: String {
        switch self {
        case .ultraLight: "HelveticaNeue-UltraLight"
        case .thin: "HelveticaNeue-Thin"
        case .light: "HelveticaNeue-Light"
        case .regular: "HelveticaNeue"
        case .medium: "HelveticaNeue-Medium"
        case .bold: "HelveticaNeue-Bold"
        case .condensedBold: "HelveticaNeue-CondensedBold"
        case .condensedBlack: "HelveticaNeue-CondensedBlack"
        }
    }

    /// PostScript name of the italic face, if Helvetica Neue has one for this weight.
    var italicName: String? {
        switch self {
        case .ultraLight: "HelveticaNeue-UltraLightItalic"
        case .thin: "HelveticaNeue-ThinItalic"
        case .light: "HelveticaNeue-LightItalic"
        case .regular: "HelveticaNeue-Italic"
        case .medium: "HelveticaNeue-MediumItalic"
        case .bold: "HelveticaNeue-BoldItalic"
        case .condensedBold, .condensedBlack: nil
        }
    }

    /// The italic face exists in the spec and is installed on this device.
    var hasItalic: Bool { italicName.map(Self.isInstalled) ?? false }

    func postScriptName(italic: Bool) -> String {
        if italic, let italicName, Self.isInstalled(italicName) { return italicName }
        return uprightName
    }

    /// Weights whose upright face is installed, in visual order.
    static var installed: [HelveticaWeight] { allCases.filter { isInstalled($0.uprightName) } }

    /// CoreText substitutes a fallback font for unknown names, so compare the result's name.
    static func isInstalled(_ postScriptName: String) -> Bool {
        let font = CTFontCreateWithName(postScriptName as CFString, 12, nil)
        return CTFontCopyPostScriptName(font) as String == postScriptName
    }
}
