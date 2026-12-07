//
//  Glass.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import SwiftUI

extension View {
    /// Liquid Glass on iOS 26+, ultra-thin material before that.
    @ViewBuilder
    func glassBackground(in shape: some Shape) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }
}

/// A round, glassy icon button for the top bar.
struct CircleIconButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .glassBackground(in: Circle())
        .accessibilityLabel(label)
    }
}
