//
//  GrabbitAddButton.swift
//  Grabbit
//

import SwiftUI

struct GrabbitAddButtonLabel: View {
    var glass = false

    var body: some View {
        Image(systemName: "plus")
            .modifier(GrabbitAddButtonChrome(glass: glass))
    }
}

/// Menu chrome has to live in the button style, not on the menu label.
/// A glass or filled circle on the label morphs with the menu and comes back as a square the size of the plus.
struct GrabbitAddButtonStyle: ButtonStyle {
    var glass = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(GrabbitAddButtonChrome(glass: glass))
    }
}

private struct GrabbitAddButtonChrome: ViewModifier {
    var glass: Bool

    /// Fixed dark ink on the sky primary fill — never flips to white in dark mode.
    private static let iconColor = Color(hex: DesignTokens.Palette.neutral[9])

    func body(content: Content) -> some View {
        let symbol = content
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(Self.iconColor)
            .frame(width: 64, height: 64)
        if glass {
            symbol
                .glassEffect(.regular.tint(DesignTokens.Color.primary).interactive(), in: Circle())
                .glassEffectTransition(.identity)
        } else {
            symbol
                .background {
                    Circle().fill(DesignTokens.Color.primary)
                }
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
