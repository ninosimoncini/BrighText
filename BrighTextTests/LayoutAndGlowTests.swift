//
//  LayoutAndGlowTests.swift
//  BrighTextTests
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreImage
import Testing
@testable import BrighText

@Suite("Glow slider")
struct GlowTests {
    @Test("0 is reference white, 100 is the HLG peak, new text starts at 64")
    func endpoints() {
        #expect(abs(Glow.brightness(for: 0) - 1) < 1e-9)
        #expect(abs(Glow.brightness(for: 100) - HDR.maxBrightness) < 1e-9)
        #expect(abs(TextOverlay().glow - 64) < 1e-6)
        #expect(abs(TextOverlay().nits - 557) < 3, "64 ≈ 557 nits, got \(TextOverlay().nits)")
        var previous = 0.0
        for g in stride(from: 0.0, through: 100, by: 5) {
            let b = Glow.brightness(for: g)
            #expect(b > previous)
            #expect(abs(Glow.value(for: b) - g) < 1e-6)
            previous = b
        }
    }

    @Test("Steps are even in HLG signal", arguments: [0.0, 25, 50, 64, 75, 100])
    func evenInHLGSignal(glow: Double) {
        // Encode the light Core Image would write for this glow and read back the HLG signal.
        let b = Glow.brightness(for: glow)
        let color = CIImage(color: CIColor(red: b, green: b, blue: b, alpha: 1, colorSpace: HDR.workingSpace)!)
        var px = [Float](repeating: 0, count: 4)
        HDR.sharedContext.render(color, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                 format: .RGBAf, colorSpace: HDR.hlg)
        let expected = 0.75 + 0.25 * glow / 100
        #expect(abs(Double(px[1]) - expected) < 0.006, "glow \(glow): HLG signal \(px[1]), expected \(expected)")
    }
}

@Suite("Wrapping and size")
struct WrappingTests {
    static let sentence = "a little sun in your feed, light finds its spot, brighter than the screen"

    static func layer(_ text: String = sentence, size: Double = 0.1, aspect: Double = 16.0 / 9) -> TextOverlay {
        TextOverlay(text: text, weight: .bold, relativeSize: size, mediaAspect: aspect)
    }

    @Test("Long text wraps by word inside 85% of the media width")
    func wrapsInsideFrame() {
        let overlay = Self.layer()
        let lines = TextRenderer.lines(for: overlay)
        #expect(lines.count > 1)
        // Breaks happen between words.
        for line in lines.dropLast() { #expect(line.hasSuffix(" ") || line.hasSuffix(",")) }
        #expect(lines.joined() == overlay.text)
        for canvas in [CGSize(width: 1920, height: 1080), CGSize(width: 393, height: 221)] {
            let block = TextRenderer.textSize(for: overlay, canvasSize: canvas)
            #expect(block.width <= canvas.width * 0.85 * 1.04 + 2, "block \(block.width) on \(canvas.width)")
        }
    }

    @Test("Preview and export break lines identically")
    func previewMatchesExport() {
        let overlay = Self.layer()
        let export = CGSize(width: 3840, height: 2160)
        // The on-screen fit is rounded to whole points, so its aspect differs slightly.
        let preview = CGSize(width: 393, height: 221)
        let exportBlock = TextRenderer.textSize(for: overlay, canvasSize: export)
        let previewBlock = TextRenderer.textSize(for: overlay, canvasSize: preview)
        let lineCount = TextRenderer.lines(for: overlay).count
        // Same number of lines → same height in units of the font size (a line is ~1.2).
        let exportLines = (exportBlock.height - 2) / overlay.fontSize(for: export)
        let previewLines = (previewBlock.height - 2) / overlay.fontSize(for: preview)
        #expect(abs(exportLines - previewLines) < 0.15, "\(exportLines) vs \(previewLines)")
        #expect(TextRenderer.displayText(for: overlay).split(separator: "\n").count == lineCount)
        #expect(abs(exportBlock.width / export.width - previewBlock.width / preview.width) < 0.02)
    }

    @Test("Smaller text fits more words per line")
    func sizeReflows() {
        let big = TextRenderer.lines(for: Self.layer(size: 0.12)).count
        let small = TextRenderer.lines(for: Self.layer(size: 0.05)).count
        #expect(small < big)
        #expect(TextRenderer.lines(for: Self.layer(size: 0.02)).count == 1)
    }

    @Test("Typed newlines are kept; a very long word still fits")
    func newlinesAndLongWords() {
        #expect(TextRenderer.lines(for: Self.layer("one\ntwo", size: 0.1)) == ["one", "two"])
        let word = String(repeating: "W", count: 40)
        let lines = TextRenderer.lines(for: Self.layer(word, size: 0.2))
        #expect(lines.count > 1 && lines.joined() == word)
    }

    @Test("Size slider covers the whole range and reflows the lines")
    func sizeSlider() {
        var overlay = Self.layer()
        overlay.sizeSliderValue = 0
        #expect(abs(overlay.relativeSize - TextOverlay.sizeRange.lowerBound) < 1e-9)
        overlay.sizeSliderValue = 1
        #expect(abs(overlay.relativeSize - TextOverlay.sizeRange.upperBound) < 1e-9)
        overlay.relativeSize = 0.2
        let position = overlay.sizeSliderValue
        overlay.sizeSliderValue = position
        #expect(abs(overlay.relativeSize - 0.2) < 1e-9)
        // Bigger letters inside the same wrap width → more lines.
        let before = TextRenderer.lines(for: overlay).count
        overlay.sizeSliderValue = position + 0.2
        #expect(TextRenderer.lines(for: overlay).count > before)
    }

    @Test("Pinch scales the block uniformly and keeps every line break", arguments: [0.5, 1.7, 3.0])
    func pinchKeepsBreaks(scale: Double) {
        let base = Self.layer()
        var pinched = base
        pinched.scale = scale
        #expect(TextRenderer.lines(for: pinched) == TextRenderer.lines(for: base))
        #expect(pinched.sizeSliderValue == base.sizeSliderValue, "pinch and slider are independent")
        let canvas = CGSize(width: 1920, height: 1080)
        let a = TextRenderer.textSize(for: base, canvasSize: canvas)
        let b = TextRenderer.textSize(for: pinched, canvasSize: canvas)
        // Same lines, re-rendered at the new size: the block scales with the pinch
        // (Helvetica's optical tracking moves widths by a few percent at most).
        #expect(abs((b.height - 2) / (a.height - 2) - scale) < 0.03 * scale)
        #expect(abs((b.width - 2) / (a.width - 2) - scale) < 0.06 * scale)
        // Rendered sharp at the new size: the mask is drawn at the scaled font size.
        let mask = try! #require(TextRenderer.mask(text: TextRenderer.displayText(for: pinched),
                                                   fontName: pinched.fontName,
                                                   fontSize: pinched.fontSize(for: canvas)))
        #expect(abs(Double(mask.height) - Double(b.height) - 2 * ceil(Double(pinched.fontSize(for: canvas)) * 0.25)) <= 2)
    }

    @Test("Pinch scale stays within sensible rendered sizes")
    func pinchLimits() {
        let overlay = TextOverlay(relativeSize: 0.1)
        #expect(overlay.clampedScale(2) == 2)
        // Whichever limit comes first: the pinch cap (8×) here, the rendered cap for big text.
        #expect(overlay.clampedScale(100) == TextOverlay.scaleRange.upperBound)
        let big = TextOverlay(relativeSize: 0.4)
        #expect(abs(big.relativeSize * big.clampedScale(100) - TextOverlay.renderedSizeRange.upperBound) < 1e-9)
        #expect(overlay.clampedScale(0.0001) >= TextOverlay.scaleRange.lowerBound)
    }
}

@Suite("Welcome block position")
struct WelcomeLayoutTests {
    /// Screen height and safe-area insets (points) from iPhone mini to Pro Max, plus a
    /// symmetric case.
    static let screens: [(height: CGFloat, top: CGFloat, bottom: CGFloat)] = [
        (812, 50, 34), (844, 47, 34), (874, 62, 34), (932, 59, 34), (956, 62, 34), (800, 20, 20),
    ]

    @Test("Sits 7% of the screen height above true center on every iPhone", arguments: 0..<6)
    func opticalCenter(index: Int) {
        let screen = Self.screens[index]
        let safeHeight = screen.height - screen.top - screen.bottom
        let offset = WelcomeLayout.blockOffset(safeHeight: safeHeight, topInset: screen.top, bottomInset: screen.bottom)
        // Center of a block centered in the safe area, then offset, in screen coordinates.
        let center = screen.top + safeHeight / 2 + offset
        let lift = (screen.height / 2 - center) / screen.height
        #expect(abs(lift - 0.07) < 1e-9)
    }
}

@Suite("Welcome brightness")
struct WelcomeBrightnessTests {
    @Test("The title is HDR, but the typing phrase is clearly brighter")
    func phraseOutshinesTitle() {
        let phrase = Glow.brightness(for: WelcomeLayout.phraseGlow)
        #expect(WelcomeLayout.titleBrightness > 1)
        #expect(phrase > WelcomeLayout.titleBrightness * 1.5)
    }
}

@Suite("Welcome description")
struct BalancedLinesTests {
    static let text = "write text that glows in HDR over your photos and videos"
    /// 8 points per character: a stand-in for real font metrics.
    static func measure(_ s: String) -> CGFloat { CGFloat(s.count) * 8 }

    @Test("Fits on one line when there's room")
    func oneLine() {
        #expect(BalancedLines.layout(Self.text, maxWidth: 1000, measure: Self.measure) == Self.text)
    }

    @Test("Two lines: the first is slightly longer, at every width", arguments: [260, 300, 330, 360, 400, 440])
    func firstLineLonger(width: Int) {
        let result = BalancedLines.layout(Self.text, maxWidth: CGFloat(width), measure: Self.measure)
        let lines = result.split(separator: "\n").map(String.init)
        #expect(lines.count == 2, "\(result)")
        guard lines.count == 2 else { return }
        let w1 = Self.measure(lines[0]), w2 = Self.measure(lines[1])
        #expect(w1 > w2, "first \(lines[0]) vs second \(lines[1])")
        #expect(w1 <= CGFloat(width) && w2 <= CGFloat(width))
        #expect(lines.joined(separator: " ") == Self.text)
        // The closest such split: moving one word down would make the second line longer.
        #expect(w1 - w2 <= 8 * 12)
    }

    @Test("Too narrow for two lines: falls back to natural wrapping")
    func fallback() {
        #expect(BalancedLines.layout(Self.text, maxWidth: 120, measure: Self.measure) == Self.text)
    }
}

@Suite("Typing and discarding")
@MainActor
struct TypingTests {
    @Test("Layers get the media aspect; edits are tracked for the discard prompt")
    func editsTracked() {
        let model = EditorModel()
        model.loadDemoPhoto()
        #expect(model.layers.count == 1)
        #expect(abs(model.layers[0].mediaAspect - 1) < 1e-9, "portrait media: width is the short side")
        #expect(!model.hasEdits, "an untouched default text needs no confirmation")
        model.update(model.layers[0].id) { $0.glow = 90 }
        #expect(model.hasEdits)
        model.closeMedia()
        #expect(!model.hasEdits)
    }

    @Test("Add types right away; leaving an empty text drops it")
    func typingFlow() {
        let model = EditorModel()
        model.loadDemoPhoto()
        let first = model.layers[0].id
        model.addLayer()
        let added = try! #require(model.editingID)
        #expect(added != first && model.selectedID == added)
        model.update(added) { $0.text = "hello" }
        model.endTyping()
        #expect(model.editingID == nil && model.layers.count == 2)

        model.beginTyping(first)
        #expect(model.editingID == first && model.selectedID == first)
        model.update(first) { $0.text = "" }
        model.endTyping()
        #expect(model.layers.count == 1 && model.selectedID == nil)
    }
}

@Suite("Welcome typewriter")
struct TypewriterTests {
    @Test("About twenty soft, lowercase phrases")
    func phrases() {
        #expect(Typewriter.phrases.count == 20)
        #expect(Set(Typewriter.phrases).count == Typewriter.phrases.count)
        for phrase in Typewriter.phrases {
            #expect(phrase == phrase.lowercased() && !phrase.isEmpty && phrase.count <= 28)
        }
    }

    @Test("Types, holds, deletes, then moves to the next phrase")
    func timeline() {
        let first = Typewriter.phrases[0]
        #expect(Typewriter.moment(at: 0).text.isEmpty)
        let typing = Typewriter.moment(at: 0.5)
        #expect(typing.isMoving && first.hasPrefix(typing.text) && !typing.text.isEmpty)
        var t = 0.0
        while Typewriter.moment(at: t).text != first { t += 0.05 }
        #expect(!Typewriter.moment(at: t + 1).isMoving)
        #expect(Typewriter.moment(at: t + 1).text == first)
        while Typewriter.moment(at: t).text == first { t += 0.05 }
        #expect(first.hasPrefix(Typewriter.moment(at: t).text), "deleting")
        while !Typewriter.moment(at: t).text.isEmpty { t += 0.05 }
        while Typewriter.moment(at: t).text.isEmpty { t += 0.05 }
        #expect(Typewriter.phrases[1].hasPrefix(Typewriter.moment(at: t).text))
        for e in stride(from: 0.0, through: 6, by: 0.5) {
            let p = Typewriter.pulse(at: e)
            #expect(p >= 0.25 && p <= 1)
        }
    }
}
