//
//  HDRCanvas.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import AVFoundation
import CoreImage
import MetalKit
import SwiftUI

/// What the canvas shows underneath the text.
enum CanvasSource {
    case still(CIImage)
    case video(VideoPlayback)

    var size: CGSize {
        switch self {
        case .still(let image): image.extent.size
        case .video(let playback): playback.info.geometry.renderSize
        }
    }

    var isAnimated: Bool {
        if case .video = self { return true }
        return false
    }

    func currentImage() -> CIImage? {
        switch self {
        case .still(let image): image
        case .video(let playback): playback.currentFrame()
        }
    }
}

/// Aspect-fits `mediaSize` inside `bounds` — shared by the renderer and the gesture layer.
nonisolated func fittedRect(for mediaSize: CGSize, in bounds: CGRect) -> CGRect {
    guard mediaSize.width > 0, mediaSize.height > 0 else { return .zero }
    return AVMakeRect(aspectRatio: mediaSize, insideRect: bounds)
}

/// Live preview in extended dynamic range: values above 1.0 render brighter than SDR white
/// on EDR-capable displays, so the glow is visible while editing.
struct HDRCanvas: UIViewRepresentable {
    var source: CanvasSource?
    var layers: [TextOverlay] = []
    /// Draws a glowing typing caret after this layer's text (in its color and brightness).
    var caret: TextOverlay? = nil
    var caretOpacity: Double = 1

    func makeCoordinator() -> CanvasRenderer { CanvasRenderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.colorPixelFormat = .rgba16Float
        view.framebufferOnly = false
        view.isOpaque = true
        view.backgroundColor = .black
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.autoResizeDrawable = true
        if let layer = view.layer as? CAMetalLayer {
            layer.wantsExtendedDynamicRangeContent = true
            layer.colorspace = HDR.extendedLinearDisplayP3
            layer.pixelFormat = .rgba16Float
        }
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let renderer = context.coordinator
        renderer.source = source
        renderer.layers = layers
        renderer.caret = caret
        renderer.caretOpacity = caretOpacity
        let animated = source?.isAnimated ?? false
        view.preferredFramesPerSecond = animated ? 60 : 30
        view.enableSetNeedsDisplay = !animated
        view.isPaused = !animated
        if !animated { view.setNeedsDisplay() }
    }
}

final class CanvasRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    var source: CanvasSource?
    var layers: [TextOverlay] = []
    var caret: TextOverlay?
    var caretOpacity: Double = 1

    private lazy var queue = device?.makeCommandQueue()
    private lazy var context: CIContext? = device.map {
        CIContext(mtlDevice: $0, options: [
            .workingColorSpace: HDR.workingSpace,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
            .name: "BrighText.preview",
        ])
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if view.isPaused { view.setNeedsDisplay() }
    }

    func draw(in view: MTKView) {
        guard let context, let queue, let drawable = view.currentDrawable,
              let commandBuffer = queue.makeCommandBuffer() else { return }
        let size = view.drawableSize
        let bounds = CGRect(origin: .zero, size: size)
        var image = CIImage(color: .black).cropped(to: bounds)

        if let source, let base = source.currentImage(), base.extent.width > 0 {
            let fit = fittedRect(for: base.extent.size, in: bounds).integral
            let scale = fit.width / base.extent.width
            let placement = CGAffineTransform(scaleX: scale, y: scale)
                .concatenating(CGAffineTransform(translationX: fit.minX, y: fit.minY))
            var frame = base.transformed(by: placement)
            // The text is laid out on a canvas the size of the fitted frame, exactly like the
            // export does on the full-resolution frame, so position and scale match.
            if let text = TextRenderer.overlayImage(for: layers, canvasSize: fit.size) {
                frame = text.transformed(by: CGAffineTransform(translationX: fit.minX, y: fit.minY))
                    .composited(over: frame)
            }
            if let caret, let bar = TextRenderer.caretImage(for: caret, canvasSize: fit.size, opacity: caretOpacity) {
                frame = bar.transformed(by: CGAffineTransform(translationX: fit.minX, y: fit.minY))
                    .composited(over: frame)
            }
            image = frame.cropped(to: fit).composited(over: image)
        }

        let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: commandBuffer)
        destination.colorSpace = HDR.extendedLinearDisplayP3
        _ = try? context.startTask(toRender: image, from: bounds, to: destination, at: .zero)
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
