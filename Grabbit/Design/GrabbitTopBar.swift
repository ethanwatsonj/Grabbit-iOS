//
//  GrabbitTopBar.swift
//  Grabbit
//

import SwiftUI

struct GrabbitTopBar<Leading: View, Trailing: View>: View {
    var title: String
    /// Prefer a scheme-locked color when this bar sits over scroll content or glass.
    var titleColor: Color = DesignTokens.Color.textPrimary
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ZStack {
            Text(title)
                .font(DesignTokens.Typography.font(size: 17, weight: .semibold))
                .foregroundStyle(titleColor)
                .lineLimit(1)
                .padding(.horizontal, 88)

            HStack(spacing: DesignTokens.Spacing.sm) {
                leading()
                Spacer(minLength: 0)
                trailing()
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .frame(minHeight: 44)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }
}

#Preview {
    let _ = DesignTokens.Typography.registerBundledFonts()
    GrabbitTopBar(title: "Grabbit") {
        Image(systemName: "gearshape")
            .frame(width: 44, height: 44)
            .accessibilityLabel("Settings")
    } trailing: {
        Text("Select")
            .font(DesignTokens.Typography.font(size: 15, weight: .regular))
            .foregroundStyle(DesignTokens.Color.textSecondary)
            .padding(.trailing, DesignTokens.Spacing.md)
            .frame(minHeight: 44)
    }
    .padding()
    .background(DesignTokens.Color.background)
}
