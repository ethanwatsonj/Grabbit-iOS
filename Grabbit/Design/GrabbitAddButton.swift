//
//  GrabbitAddButton.swift
//  Grabbit
//

import SwiftUI

struct GrabbitAddButtonLabel: View {
    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(DesignTokens.Color.textOnPrimary)
            .frame(width: 56, height: 56)
            .background(DesignTokens.Color.primary, in: Circle())
            .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
    }
}

#Preview {
    GrabbitAddButtonLabel()
        .padding(DesignTokens.Spacing.xl)
        .background(DesignTokens.Color.background)
}
