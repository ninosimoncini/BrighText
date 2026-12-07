//
//  PhotoSource.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreImage
import ImageIO

nonisolated enum PhotoError: LocalizedError {
    case unreadable
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .unreadable: "This photo couldn't be opened."
        case .encodingFailed: "The HDR photo couldn't be encoded."
        }
    }
}

/// A decoded still in the extended-linear working space.
///
/// Gain-map photos (iPhone HDR, ISO 21496-1) are expanded to their HDR rendition, and
/// PQ/HLG stills keep their levels, so values above 1.0 in the source are preserved.
nonisolated struct PhotoSource: @unchecked Sendable {
    /// Full resolution, upright, extent origin at zero.
    let image: CIImage
    /// Small, pre-rendered copy for the live preview (still extended range).
    let preview: CIImage
    /// Peak of the source relative to SDR white; 1 for SDR images.
    let headroom: Float
    /// The photo's own SDR rendition, when it has one (iPhone gain-map HDR photos). Used
    /// as-is for our SDR fallback, so thumbnails look exactly like the original.
    let sdrImage: CIImage?

    var isHDR: Bool { headroom > 1.01 }
    var size: CGSize { image.extent.size }

    init(data: Data, context: CIContext = HDR.sharedContext, previewMaxDimension: CGFloat = 2048) throws {
        guard var image = CIImage(data: data, options: [.expandToHDR: true, .applyOrientationProperty: true]) else {
            throw PhotoError.unreadable
        }
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        // The primary image of a gain-map photo is the SDR picture the camera made.
        var sdr = CIImage(data: data, options: [.applyOrientationProperty: true])
        sdr = sdr?.transformed(by: CGAffineTransform(translationX: -(sdr?.extent.minX ?? 0), y: -(sdr?.extent.minY ?? 0)))
        let primaryIsSDR = sdr?.colorSpace.map { !CGColorSpaceUsesITUR_2100TF($0) } ?? false
        let usable = primaryIsSDR && sdr?.extent.size == image.extent.size ? sdr : nil
        try self.init(image: image, sdrImage: usable, context: context, previewMaxDimension: previewMaxDimension)
    }

    init(image: CIImage, sdrImage: CIImage? = nil, context: CIContext = HDR.sharedContext,
         previewMaxDimension: CGFloat = 2048) throws {
        guard !image.extent.isInfinite, image.extent.width >= 1, image.extent.height >= 1 else {
            throw PhotoError.unreadable
        }
        self.image = image

        var headroom = image.contentHeadroom
        let hdrTransfer = image.colorSpace.map { CGColorSpaceUsesITUR_2100TF($0) } ?? false
        if headroom <= 1, hdrTransfer { headroom = Float(HDR.maxBrightness) }
        self.headroom = max(1, headroom)
        self.sdrImage = self.headroom > 1.01 ? sdrImage : nil

        let scale = min(1, previewMaxDimension / max(image.extent.width, image.extent.height))
        let scaled = scale < 1
            ? image.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
            : image
        let rect = CGRect(origin: .zero, size: CGSize(width: (image.extent.width * scale).rounded(),
                                                      height: (image.extent.height * scale).rounded()))
        // Half-float in extended linear space keeps HDR values in the preview copy.
        if let cg = context.createCGImage(scaled, from: rect, format: .RGBAh, colorSpace: HDR.workingSpace) {
            preview = CIImage(cgImage: cg)
        } else {
            preview = scaled
        }
    }
}
