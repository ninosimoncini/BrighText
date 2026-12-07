//
//  PhotoExporter.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreImage
import ImageIO

/// Writes an HDR HEIC with an ISO 21496-1 gain map (Apple adaptive HDR).
///
/// The primary image is the SDR fallback: the original's own SDR picture (for iPhone HDR
/// photos, the camera's SDR rendition; tone-mapped only for HDR files that have none) with
/// the text at 1× brightness, i.e. plain white. The gain map carries the HDR rendition:
/// original levels plus the text at full brightness.
nonisolated enum PhotoExporter {
    static func renditions(for source: PhotoSource, layers: [TextOverlay]) -> (sdr: CIImage, hdr: CIImage) {
        let canvas = source.size
        let rect = CGRect(origin: .zero, size: canvas)

        let hdrText = TextRenderer.overlayImage(for: layers, canvasSize: canvas)
        let hdr = (hdrText.map { $0.composited(over: source.image) } ?? source.image).cropped(to: rect)

        let sdrLayers = layers.map { layer -> TextOverlay in
            var sdrLayer = layer
            sdrLayer.brightness = 1
            return sdrLayer
        }
        let sdrBase = source.sdrImage ?? (source.isHDR
            ? source.image.applyingFilter("CIToneMapHeadroom", parameters: [
                "inputSourceHeadroom": source.headroom,
                "inputTargetHeadroom": 1,
            ])
            : source.image)
        let sdrText = TextRenderer.overlayImage(for: sdrLayers, canvasSize: canvas)
        let sdr = (sdrText.map { $0.composited(over: sdrBase) } ?? sdrBase).cropped(to: rect)
        return (sdr, hdr)
    }

    @concurrent
    static func heicData(for source: PhotoSource, layers: [TextOverlay],
                         context: CIContext = HDR.sharedContext) async throws -> Data {
        let (sdr, hdr) = renditions(for: source, layers: layers)
        let options: [CIImageRepresentationOption: Any] = [
            .hdrImage: hdr,
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92,
        ]
        guard let data = context.heifRepresentation(of: sdr, format: .RGBA8, colorSpace: HDR.displayP3,
                                                    options: options) else {
            throw PhotoError.encodingFailed
        }
        return data
    }
}
