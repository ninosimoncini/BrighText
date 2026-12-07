//
//  ToolPanels.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import SwiftUI

struct ToolPanel: View {
    let tool: EditorTool
    @Binding var layer: TextOverlay

    var body: some View {
        Group {
            switch tool {
            case .font: FontPanel(overlay: $layer)
            case .color: ColorPanel(color: $layer.color)
            case .glow: GlowPanel(glow: $layer.glow)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassBackground(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

// MARK: - Font

private struct FontPanel: View {
    @Binding var overlay: TextOverlay
    private let weights = HelveticaWeight.installed

    var body: some View {
        VStack(spacing: 12) {
            styleRow
            // Like Edits: letter size inside a fixed wrap width, so lines reflow as it moves.
            // (Pinch is separate: it scales the finished block without touching the breaks.)
            HStack(spacing: 12) {
                Image(systemName: "textformat.size.smaller")
                    .foregroundStyle(.secondary)
                Slider(value: $overlay.sizeSliderValue, in: 0...1)
                    .tint(.white)
                    .accessibilityLabel("Size")
                    .accessibilityValue("\(Int((overlay.sizeSliderValue * 100).rounded())) percent")
                Image(systemName: "textformat.size.larger")
            }
        }
    }

    private var styleRow: some View {
        HStack(spacing: 10) {
            Button {
                overlay.italic.toggle()
            } label: {
                Image(systemName: "italic")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(overlay.italic && overlay.weight.hasItalic ? Color.white : Color.white.opacity(0.08),
                                in: Circle())
                    .foregroundStyle(overlay.italic && overlay.weight.hasItalic ? Color.black : Color.white)
            }
            .buttonStyle(.plain)
            .disabled(!overlay.weight.hasItalic)
            .opacity(overlay.weight.hasItalic ? 1 : 0.35)
            .accessibilityLabel("Italic")
            .accessibilityAddTraits(overlay.italic ? .isSelected : [])

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(weights) { weight in
                            let selected = weight == overlay.weight
                            Button {
                                overlay.weight = weight
                            } label: {
                                Text(weight.displayName)
                                    .font(.custom(weight.postScriptName(italic: overlay.italic), fixedSize: 16))
                                    .padding(.horizontal, 14)
                                    .frame(height: 34)
                                    .background(selected ? Color.white : Color.white.opacity(0.08), in: Capsule())
                                    .foregroundStyle(selected ? Color.black : Color.white)
                            }
                            .buttonStyle(.plain)
                            .id(weight)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .onAppear { proxy.scrollTo(overlay.weight, anchor: .center) }
            }
        }
    }
}

// MARK: - Color

private struct ColorPanel: View {
    @Binding var color: LinearColor
    @Environment(\.self) private var environment

    private struct Swatch: Identifiable {
        let name: String
        let r, g, b: Double
        var id: String { name }
        var linear: LinearColor { LinearColor(sRGBRed: r, green: g, blue: b) }
        var display: Color { Color(.sRGB, red: r, green: g, blue: b) }
    }

    private let swatches = [
        Swatch(name: "White", r: 1, g: 1, b: 1),
        Swatch(name: "Yellow", r: 1, g: 0.85, b: 0.3),
        Swatch(name: "Orange", r: 1, g: 0.58, b: 0.22),
        Swatch(name: "Red", r: 1, g: 0.27, b: 0.3),
        Swatch(name: "Pink", r: 1, g: 0.4, b: 0.7),
        Swatch(name: "Purple", r: 0.7, g: 0.45, b: 1),
        Swatch(name: "Blue", r: 0.3, g: 0.6, b: 1),
        Swatch(name: "Cyan", r: 0.35, g: 0.9, b: 1),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(swatches) { swatch in
                let selected = isClose(swatch.linear, color)
                Button {
                    color = swatch.linear
                } label: {
                    Circle()
                        .fill(swatch.display)
                        .frame(width: 26, height: 26)
                        .padding(3)
                        .overlay(Circle().stroke(.white, lineWidth: selected ? 2 : 0))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(swatch.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            ColorPicker("Custom color", selection: pickerBinding, supportsOpacity: false)
                .labelsHidden()
                .frame(maxWidth: .infinity)
        }
    }

    private var pickerBinding: Binding<Color> {
        Binding {
            Color(.sRGBLinear, red: color.red, green: color.green, blue: color.blue)
        } set: { newValue in
            let resolved = newValue.resolve(in: environment)
            color = LinearColor(red: Double(resolved.linearRed),
                                green: Double(resolved.linearGreen),
                                blue: Double(resolved.linearBlue))
        }
    }

    private func isClose(_ a: LinearColor, _ b: LinearColor) -> Bool {
        abs(a.red - b.red) + abs(a.green - b.green) + abs(a.blue - b.blue) < 0.01
    }
}

// MARK: - Glow

private struct GlowPanel: View {
    @Binding var glow: Double

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.min")
                .foregroundStyle(.secondary)
            Slider(value: roundedGlow, in: Glow.range, step: 1)
                .tint(.white)
                .accessibilityLabel("Glow")
                .accessibilityValue("\(Int(glow.rounded()))")
            Text("\(Int(glow.rounded()))")
                .font(.body.monospacedDigit().weight(.medium))
                .frame(minWidth: 32, alignment: .trailing)
                .contentTransition(.numericText())
        }
    }

    /// Whole steps, so the number and the light always agree.
    private var roundedGlow: Binding<Double> {
        Binding(get: { glow.rounded() }, set: { glow = $0.rounded() })
    }
}
