//
//  GrabbitAddButton.swift
//  Grabbit
//

import SwiftUI

struct GrabbitAddButtonLabel: View {
    var glass = false

    /// Fixed dark ink on the sky primary fill — never flips to white in dark mode.
    private static let iconColor = Color(hex: DesignTokens.Palette.neutral[9])

    var body: some View {
        let symbol = Image(systemName: "plus")
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(Self.iconColor)
            .frame(width: 64, height: 64)
        if glass {
            symbol.glassEffect(.regular.tint(DesignTokens.Color.primary).interactive(), in: Circle())
        } else {
            symbol
                .background(DesignTokens.Color.primary, in: Circle())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
        }
    }
}

#Preview {
    HStack(spacing: DesignTokens.Spacing.xl) {
        GrabbitAddButtonLabel()
        GrabbitAddButtonLabel(glass: true)
    }
    .padding(DesignTokens.Spacing.xl)
    .background(DesignTokens.Color.background)
}
