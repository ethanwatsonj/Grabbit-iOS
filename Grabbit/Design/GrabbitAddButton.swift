//
//  GrabbitAddButton.swift
//  Grabbit
//

import SwiftUI

struct GrabbitAddButtonLabel: View {
    var glass = false

    var body: some View {
        let symbol = Image(systemName: "plus")
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(glass ? DesignTokens.Color.textPrimary : DesignTokens.Color.textOnPrimary)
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
