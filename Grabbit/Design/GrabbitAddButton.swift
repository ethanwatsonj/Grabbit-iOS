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
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let symbol = content
            .font(.system(size: 20, weight: .semibold))
            .frame(width: 48, height: 48)
            .contentShape(Circle())
        if glass {
            // White glass stays light over dark photos; regular glass alone samples the backdrop.
            symbol
                .foregroundStyle(DesignTokens.Color.textPrimary(.light))
                .glassEffect(.regular.tint(.white).interactive(), in: Circle())
                .glassEffectTransition(.identity)
                .contentShape(Circle())
                .environment(\.colorScheme, .light)
        } else {
            symbol
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .background {
                    Circle().fill(DesignTokens.Color.surface)
                }
                .overlay {
                    Circle().strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
                }
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.12 : 0.08), radius: 6, y: 4)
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
