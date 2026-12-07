//
//  TextRenderer.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreImage
import CoreText
import Foundation

/// Turns a ``TextOverlay`` into an extended-linear `CIImage` whose pixels can exceed 1.0.
///
/// CoreText draws a white, antialiased mask once (cached). Core Image then scales it by
/// `linear color × brightness`, so a white text at 4.93× has value 4.93 in the working
/// space — which the HLG encoder maps to the 1000-nit peak.
nonisolated enum TextRenderer {
    /// Masks only depend on text, face and size; position and color are applied in Core Image.
    nonisolated(unsafe) private static let maskCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 12
        return cache
    }()

    nonisolated(unsafe) private static let lineCache: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.countLimit = 64
        return cache
    }()

    /// Line breaks are decided at this size and reused at every resolution.
    private static let referenceFontSize: CGFloat = 100

    /// Guard against absurd allocations (e.g. a huge pinch on an 8K frame).
    private static let maxMaskPixels = 120_000_000

    /// The full overlay positioned on a canvas of `canvasSize` (origin at zero, y-up).
    static func overlayImage(for overlay: TextOverlay, canvasSize: CGSize) -> CIImage? {
        guard canvasSize.width > 0, canvasSize.height > 0, !overlay.isEmpty else { return nil }
        let fontSize = overlay.fontSize(for: canvasSize)
        guard let mask = mask(text: displayText(for: overlay), fontName: overlay.fontName, fontSize: fontSize)
        else { return nil }

        let c = overlay.color.scaled(by: overlay.brightness)
        // The mask is premultiplied white (rgb == alpha) and untagged, so it's taken
        // as-is into the linear working space. The matrix result is unclamped.
        let tinted = CIImage(cgImage: mask, options: [.colorSpace: NSNull()])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(c.red), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: CGFloat(c.green), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(c.blue), w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            ])

        // Normalized center has a top-left origin; Core Image is y-up.
        let cx = overlay.center.x * canvasSize.width
        let cy = (1 - overlay.center.y) * canvasSize.height
        let halfW = CGFloat(mask.width) / 2
        let halfH = CGFloat(mask.height) / 2
        guard overlay.rotation != 0 else {
            // Pixel-aligned when upright keeps the glyph edges crisp.
            return tinted.transformed(by: CGAffineTransform(translationX: (cx - halfW).rounded(),
                                                            y: (cy - halfH).rounded()))
        }
        // Clockwise on screen (y-down) is a negative angle in Core Image's y-up space.
        let transform = CGAffineTransform(translationX: -halfW, y: -halfH)
            .concatenating(CGAffineTransform(rotationAngle: -overlay.rotation))
            .concatenating(CGAffineTransform(translationX: cx, y: cy))
        return tinted.transformed(by: transform)
    }

    /// All layers, later ones on top.
    static func overlayImage(for layers: [TextOverlay], canvasSize: CGSize) -> CIImage? {
        layers.compactMap { overlayImage(for: $0, canvasSize: canvasSize) }
            .reduce(nil as CIImage?) { below, layer in below.map { layer.composited(over: $0) } ?? layer }
    }

    /// Size of the laid-out text block (no padding), in canvas pixels.
    static func textSize(for overlay: TextOverlay, canvasSize: CGSize) -> CGSize {
        guard !overlay.isEmpty else { return .zero }
        let framesetter = makeFramesetter(text: displayText(for: overlay), fontName: overlay.fontName,
                                          fontSize: overlay.fontSize(for: canvasSize))
        return suggestedSize(framesetter)
    }

    // MARK: - Wrapping

    /// The text with its automatic word-wrap breaks made explicit.
    ///
    /// Breaks are computed once at a fixed reference size, where the wrap width is
    /// `wrapFraction × media width` expressed in that font size. They depend only on the
    /// text, face, relative size and media aspect, never on pixels — so the live preview
    /// and the full-resolution export always break in the same places.
    static func lines(for overlay: TextOverlay) -> [String] {
        let width = referenceFontSize * CGFloat(TextOverlay.wrapFraction * overlay.mediaAspect / overlay.relativeSize)
        let key = "\(overlay.fontName)|\(width)|\(overlay.text)" as NSString
        if let cached = lineCache.object(forKey: key) as? [String] { return cached }

        let font = CTFontCreateWithName(overlay.fontName as CFString, referenceFontSize, nil)
        var result: [String] = []
        let paragraphs = overlay.text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
        for paragraph in paragraphs {
            let string = NSAttributedString(string: String(paragraph), attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
            ])
            let typesetter = CTTypesetterCreateWithAttributedString(string as CFAttributedString)
            let length = string.length
            guard length > 0 else { result.append(""); continue }
            let ns = string.string as NSString
            var start = 0
            while start < length {
                let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(width)))
                result.append(ns.substring(with: NSRange(location: start, length: min(count, length - start))))
                start += count
            }
        }
        lineCache.setObject(result as NSArray, forKey: key)
        return result
    }

    static func displayText(for overlay: TextOverlay) -> String {
        lines(for: overlay).joined(separator: "\n")
    }

    /// Where the typing caret goes (after the last character), in the text block's own
    /// coordinates: origin at the block's top-left, y down, in canvas pixels.
    static func caretRect(for overlay: TextOverlay, canvasSize: CGSize) -> CGRect {
        let fontSize = overlay.fontSize(for: canvasSize)
        let font = CTFontCreateWithName(overlay.fontName as CFString, fontSize, nil)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let caretWidth = max(1, (fontSize * 0.07).rounded())
        guard !overlay.isEmpty else {
            return CGRect(x: -caretWidth / 2, y: -(ascent + descent) / 2, width: caretWidth, height: ascent + descent)
        }
        // Same text and frame as the mask; a trailing newline gets its own empty last line.
        var text = displayText(for: overlay)
        let endsWithNewline = text.hasSuffix("\n")
        if endsWithNewline { text += " " }
        let framesetter = makeFramesetter(text: text, fontName: overlay.fontName, fontSize: fontSize)
        let size = suggestedSize(framesetter)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                             CGPath(rect: CGRect(origin: .zero, size: size), transform: nil), nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        guard let last = lines.last else { return .zero }
        var origin = CGPoint.zero
        CTFrameGetLineOrigins(frame, CFRange(location: lines.count - 1, length: 1), &origin)
        let pen = CTLineGetPenOffsetForFlush(last, 0.5, Double(size.width))
        let width = endsWithNewline ? 0 : CTLineGetTypographicBounds(last, nil, nil, nil)
        let x = endsWithNewline ? size.width / 2 : CGFloat(pen + width)
        return CGRect(x: x + caretWidth * 0.6, y: size.height - origin.y - ascent,
                      width: caretWidth, height: ascent + descent)
    }

    /// A soft, rounded caret in the text's own HDR color, positioned on the canvas
    /// (same coordinate system as ``overlayImage(for:canvasSize:)``). `opacity` blinks it.
    static func caretImage(for overlay: TextOverlay, canvasSize: CGSize, opacity: Double) -> CIImage? {
        guard canvasSize.width > 0, canvasSize.height > 0, opacity > 0.001 else { return nil }
        let local = caretRect(for: overlay, canvasSize: canvasSize)
        guard local.height > 0 else { return nil }
        let block = overlay.isEmpty ? .zero : textSize(for: overlay, canvasSize: canvasSize)
        // Block-local (y-down, origin top-left) → offset from the block center, y-up.
        let dx = local.midX - block.width / 2
        let dy = -(local.midY - block.height / 2)
        let rect = CGRect(x: -local.width / 2, y: -local.height / 2, width: local.width, height: local.height)
        let c = overlay.color.scaled(by: overlay.brightness * opacity)
        guard let bar = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: rect),
            "inputRadius": local.width / 2,
            "inputColor": CIColor(red: 1, green: 1, blue: 1, alpha: 1, colorSpace: HDR.workingSpace)!,
        ])?.outputImage else { return nil }
        let tinted = bar.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(c.red), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: CGFloat(c.green), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(c.blue), w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity)),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        ])
        let cx = overlay.center.x * canvasSize.width
        let cy = (1 - overlay.center.y) * canvasSize.height
        let transform = CGAffineTransform(translationX: dx, y: dy)
            .concatenating(CGAffineTransform(rotationAngle: -overlay.rotation))
            .concatenating(CGAffineTransform(translationX: cx, y: cy))
        return tinted.transformed(by: transform)
    }

    // MARK: - Mask

    static func mask(text: String, fontName: String, fontSize: CGFloat) -> CGImage? {
        let size = (fontSize * 4).rounded() / 4 // quarter-point steps keep the cache useful while pinching
        let key = "\(fontName)|\(size)|\(text)" as NSString
        if let cached = maskCache.object(forKey: key) { return cached }

        let framesetter = makeFramesetter(text: text, fontName: fontName, fontSize: size)
        let textSize = suggestedSize(framesetter)
        // Room for italic overhang and glyph overshoot beyond typographic bounds.
        let pad = ceil(size * 0.25)
        let width = Int(textSize.width + 2 * pad)
        let height = Int(textSize.height + 2 * pad)
        guard width > 0, height > 0, width * height <= maxMaskPixels else { return nil }

        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setShouldAntialias(true)
        context.setShouldSmoothFonts(false)

        let path = CGPath(rect: CGRect(x: pad, y: pad, width: textSize.width, height: textSize.height), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, context)

        guard let image = context.makeImage() else { return nil }
        maskCache.setObject(image, forKey: key)
        return image
    }

    private static func makeFramesetter(text: String, fontName: String, fontSize: CGFloat) -> CTFramesetter {
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        var alignment = CTTextAlignment.center
        let paragraph = withUnsafeBytes(of: &alignment) { raw in
            var setting = CTParagraphStyleSetting(spec: .alignment,
                                                  valueSize: MemoryLayout<CTTextAlignment>.size,
                                                  value: raw.baseAddress!)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        return CTFramesetterCreateWithAttributedString(string as CFAttributedString)
    }

    private static func suggestedSize(_ framesetter: CTFramesetter) -> CGSize {
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let s = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: 0),
                                                             nil, unbounded, nil)
        // +2 avoids CoreText dropping the last line to sub-pixel rounding.
        return CGSize(width: ceil(s.width) + 2, height: ceil(s.height) + 2)
    }
}
