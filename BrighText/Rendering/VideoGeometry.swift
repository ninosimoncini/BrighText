//
//  VideoGeometry.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import CoreGraphics
import CoreImage

/// Converts a track's `preferredTransform` (UIKit-style, y-down) into a Core Image
/// transform (y-up) that maps encoded frames onto an upright canvas at the origin.
nonisolated struct VideoGeometry: Equatable, Sendable {
    let naturalSize: CGSize
    let preferredTransform: CGAffineTransform
    /// Upright output size, rounded to even pixels for 4:2:0 encoding.
    let renderSize: CGSize
    /// Applied to `CIImage(cvPixelBuffer:)` of an encoded frame.
    let ciTransform: CGAffineTransform

    init(naturalSize: CGSize, preferredTransform: CGAffineTransform) {
        self.naturalSize = naturalSize
        self.preferredTransform = preferredTransform

        var rotation = preferredTransform
        rotation.tx = 0
        rotation.ty = 0
        let rotated = CGRect(origin: .zero, size: naturalSize).applying(rotation)
        let upright = CGSize(width: rotated.width.rounded(), height: rotated.height.rounded())

        let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: naturalSize.height)
        let move = CGAffineTransform(translationX: -rotated.minX, y: -rotated.minY)
        let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: upright.height)
        ciTransform = flipIn.concatenating(rotation).concatenating(move).concatenating(flipOut)

        func even(_ v: CGFloat) -> CGFloat { max(2, (v / 2).rounded() * 2) }
        renderSize = CGSize(width: even(upright.width), height: even(upright.height))
    }

    /// An upright frame cropped to the render canvas.
    func upright(_ frame: CIImage) -> CIImage {
        frame.transformed(by: ciTransform).cropped(to: CGRect(origin: .zero, size: renderSize))
    }
}
