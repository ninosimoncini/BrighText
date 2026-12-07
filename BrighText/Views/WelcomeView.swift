//
//  WelcomeView.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreImage
import PhotosUI
import SwiftUI

struct WelcomeView: View {
    @Bindable var model: EditorModel
    @State private var pickerItem: PhotosPickerItem?
    @State private var blockOffset: CGFloat = 0

    var body: some View {
        let isLoading = model.isLoading
        ZStack {
            // One block at the optical center: the glowing phrase reads as the logo, the name
            // sits right under it, then the description.
            VStack(spacing: 6) {
                TypewriterGlow()
                    .frame(maxWidth: .infinity)
                VStack(spacing: 10) {
                    Text("BrighText")
                        .font(.custom("HelveticaNeue-Medium", size: 44, relativeTo: .largeTitle))
                        .foregroundStyle(WelcomeLayout.titleColor)
                        .allowedDynamicRange(.high)
                        .accessibilityAddTraits(.isHeader)
                    BalancedDescription(text: "write text that glows in HDR over your photos and videos")
                        .padding(.horizontal, 32)
                }
            }
            .frame(maxHeight: .infinity)
            .offset(y: blockOffset)

            VStack {
                Spacer()
                PhotosPicker(selection: $pickerItem, matching: .any(of: [.images, .videos]),
                             preferredItemEncoding: .current) {
                    Group {
                        if isLoading {
                            ProgressView().tint(.black)
                        } else {
                            Text("Select a photo or video")
                        }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(.white, in: Capsule())
                    .foregroundStyle(.black)
                }
                .disabled(model.isLoading)
                .padding(.horizontal, 28)
                .padding(.bottom, 16)
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            WelcomeLayout.blockOffset(safeHeight: proxy.size.height,
                                      topInset: proxy.safeAreaInsets.top,
                                      bottomInset: proxy.safeAreaInsets.bottom)
        } action: { blockOffset = $0 }
        .background(Color.black.ignoresSafeArea())
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                await model.load(item)
                pickerItem = nil
            }
        }
    }
}

nonisolated enum WelcomeLayout {
    /// Share of the screen height the centered block is raised above true center.
    static let opticalLift: CGFloat = 0.07

    /// The typing phrase's Glow: the brightest thing on the screen.
    static let phraseGlow: Double = 82

    /// The title is HDR too, but a step below the phrase: 2× SDR white (about 406 nits)
    /// against the phrase's 3.7× (about 745 nits), so what the app makes stays the brightest.
    static let titleBrightness: Double = 2

    /// White pushed above SDR white by `titleBrightness`. Before iOS 26 SwiftUI text can't be
    /// HDR, so it stays plain white.
    static var titleColor: Color {
        if #available(iOS 26.0, *) {
            Color.white.exposureAdjust(log2(titleBrightness))
        } else {
            Color.white
        }
    }

    /// Vertical offset for a block centered in the safe area so that it ends up `opticalLift`
    /// of the full screen height above the screen's true center. The safe area is usually
    /// taller at the top than at the bottom, so its center is first moved back to the screen's.
    static func blockOffset(safeHeight: CGFloat, topInset: CGFloat, bottomInset: CGFloat) -> CGFloat {
        let screenHeight = safeHeight + topInset + bottomInset
        return (bottomInset - topInset) / 2 - screenHeight * opticalLift
    }
}

/// The description, broken so that when it needs two lines the first is a little longer
/// than the second. The break is chosen for the actual width and text size.
private struct BalancedDescription: View {
    let text: String
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let font = UIFont.preferredFont(forTextStyle: .callout)
        let _ = dynamicTypeSize // re-measure when the text size changes
        Text(width > 0 ? BalancedLines.layout(text, maxWidth: width - 2) { line in
            ceil((line as NSString).size(withAttributes: [.font: font]).width)
        } : text)
            .font(.callout)
            .multilineTextAlignment(.center)
            .foregroundStyle(.white.opacity(0.55))
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityLabel(text)
    }
}

/// Chooses where a short text breaks onto two lines.
nonisolated enum BalancedLines {
    /// One line if it fits; otherwise the two-line split whose first line is the shortest
    /// possible amount *longer* than the second. Falls back to natural wrapping when no
    /// such split fits (very narrow widths or very large text).
    static func layout(_ text: String, maxWidth: CGFloat, measure: (String) -> CGFloat) -> String {
        guard measure(text) > maxWidth else { return text }
        let words = text.split(separator: " ").map(String.init)
        guard words.count > 1 else { return text }
        var best: (text: String, difference: CGFloat)?
        for k in 1..<words.count {
            let first = words[..<k].joined(separator: " ")
            let second = words[k...].joined(separator: " ")
            let w1 = measure(first), w2 = measure(second)
            guard w1 <= maxWidth, w2 <= maxWidth, w1 > w2 else { continue }
            if best == nil || w1 - w2 < best!.difference { best = (first + "\n" + second, w1 - w2) }
        }
        return best?.text ?? text
    }
}

/// Soft phrases typed in real HDR light, letter by letter, with a glowing caret that
/// breathes in a slow wave. Drawn through the same EDR pipeline as the editor, so on an
/// HDR screen it's brighter than everything else on the page.
private struct TypewriterGlow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    /// Same aspect as the view's canvas; only the ratio matters (text is laid out relatively).
    /// Wide and short: room for two lines of the phrase without a tall empty band.
    private static let canvasSize = CGSize(width: 1500, height: 400)
    private static let canvas = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: canvasSize))

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let moment = reduceMotion
                ? Typewriter.Moment(text: "make it glow", isMoving: false)
                : Typewriter.moment(at: timeline.date.timeIntervalSince(start))
            let layer = Self.layer(text: moment.text)
            let pulse = moment.isMoving ? 1 : Typewriter.pulse(at: timeline.date.timeIntervalSince(start))
            GeometryReader { geometry in
                let size = geometry.size
                ZStack {
                    HDRCanvas(source: .still(Self.canvas), layers: [layer], caret: layer, caretOpacity: pulse)
                    SelectionOutline(size: outlineSize(for: layer, in: size))
                        .position(x: size.width / 2, y: size.height / 2)
                        .animation(.smooth(duration: 0.25), value: moment.text)
                }
            }
            .aspectRatio(Self.canvasSize, contentMode: .fit)
            .accessibilityElement()
            .accessibilityLabel(moment.text.isEmpty ? "Glowing text cursor" : moment.text)
        }
    }

    private static func layer(text: String) -> TextOverlay {
        TextOverlay(text: text, weight: .light, brightness: Glow.brightness(for: WelcomeLayout.phraseGlow),
                    relativeSize: 0.2375, mediaAspect: TextOverlay.aspect(of: canvasSize))
    }

    /// Hugs the typed text plus the caret, never smaller than an empty caret's box.
    private func outlineSize(for layer: TextOverlay, in size: CGSize) -> CGSize {
        let text = TextRenderer.textSize(for: layer, canvasSize: size)
        let fontSize = layer.fontSize(for: size)
        let caretRoom = fontSize * 0.3
        return CGSize(width: max(fontSize * 0.6, text.width + 2 * caretRoom),
                      height: max(fontSize * 1.25, text.height))
    }
}

/// Timing for the welcome typewriter, as a pure function of elapsed time.
nonisolated enum Typewriter {
    static let phrases = [
        "make it glow",
        "a little sun in your feed",
        "light finds its spot",
        "brighter than the screen",
        "write with light",
        "golden hour, all day",
        "say it softly, in light",
        "a glow of your own",
        "let it shimmer",
        "tiny stars in letters",
        "warm light, kind words",
        "the brightest part",
        "moonlight on the page",
        "glow a little louder",
        "light it up, gently",
        "where words catch the sun",
        "shine on, softly",
        "a spark for every story",
        "small words, big light",
        "here comes the sun",
    ]

    struct Moment: Equatable {
        var text: String
        /// Typing or deleting (the caret stays solid, like a real cursor).
        var isMoving: Bool
    }

    private static let hold = 2.4, gap = 0.6, deleteStep = 0.035

    /// Per-letter delay with a gentle, human rhythm (deterministic).
    private static func typeStep(_ i: Int) -> Double {
        let r = (sin(Double(i) * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1)
        return 0.075 + 0.05 * abs(r)
    }

    private static func duration(of phrase: String) -> Double {
        (0..<phrase.count).reduce(0) { $0 + typeStep($1) } + hold + Double(phrase.count) * deleteStep + gap
    }

    private static let cycle = phrases.reduce(0) { $0 + duration(of: $1) }

    static func moment(at elapsed: Double) -> Moment {
        var t = max(0, elapsed).truncatingRemainder(dividingBy: cycle)
        for phrase in phrases {
            let letters = Array(phrase)
            // Typing.
            for i in letters.indices {
                let step = typeStep(i)
                if t < step { return Moment(text: String(letters[..<i]), isMoving: true) }
                t -= step
            }
            if t < hold { return Moment(text: phrase, isMoving: false) }
            t -= hold
            // Deleting.
            let deleting = Double(letters.count) * deleteStep
            if t < deleting {
                let removed = Int(t / deleteStep) + 1
                return Moment(text: String(letters[..<max(0, letters.count - removed)]), isMoving: true)
            }
            t -= deleting
            if t < gap { return Moment(text: "", isMoving: false) }
            t -= gap
        }
        return Moment(text: "", isMoving: false)
    }

    /// Slow, wave-like breathing of the caret: 0.25 ... 1 over ~2.4 s.
    static func pulse(at elapsed: Double) -> Double {
        let wave = 0.5 + 0.5 * cos(elapsed * 2 * .pi / 2.4)
        return 0.25 + 0.75 * wave * wave * (3 - 2 * wave)
    }
}
