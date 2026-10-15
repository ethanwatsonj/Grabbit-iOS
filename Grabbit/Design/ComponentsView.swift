//
//  ComponentsView.swift
//  Grabbit
//

import SwiftUI

struct ComponentsView: View {
    @State private var selectedTool = "spotlight"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xl) {
                colorRamps
                semanticColors
                typeScale
                spacingScale
                radii
                buttons
                topBar
                addButton
                toolRail
            }
            .padding(DesignTokens.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DesignTokens.Color.background)
        .navigationTitle("Components")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var colorRamps: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            sectionTitle("Color ramps")
            ramp("Primary · Palette.blue", values: DesignTokens.Palette.blue)
            ramp("Palette.neutral", values: DesignTokens.Palette.neutral)
            ramp("Palette.clay", values: DesignTokens.Palette.clay)
            ramp("Palette.annotation", values: DesignTokens.Palette.annotation)
        }
    }

    private var semanticColors: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionTitle("Semantic colors")
            swatch("Color.background", DesignTokens.Color.background)
            swatch("Color.surface", DesignTokens.Color.surface)
            swatch("Color.textPrimary", DesignTokens.Color.textPrimary)
            swatch("Color.textSecondary", DesignTokens.Color.textSecondary)
            swatch("Color.textTertiary", DesignTokens.Color.textTertiary)
            swatch("Color.primary", DesignTokens.Color.primary)
            swatch("Color.primaryBright", DesignTokens.Color.primaryBright)
            swatch("Color.textOnPrimary", DesignTokens.Color.textOnPrimary)
            swatch("Color.separator", DesignTokens.Color.separator)
            swatch("Color.danger", DesignTokens.Color.danger)
            swatch("Color.field", DesignTokens.Color.field)
        }
    }

    private var typeScale: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionTitle("Type")
            typeRow("Typography.caption", DesignTokens.Typography.caption, "Caption")
            typeRow("Typography.label", DesignTokens.Typography.label, "Label")
            typeRow("Typography.body", DesignTokens.Typography.body, "Body")
            typeRow("Typography.button", DesignTokens.Typography.button, "Button")
            typeRow("Typography.title", DesignTokens.Typography.title, "Title")
        }
    }

    private var spacingScale: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionTitle("Spacing")
            spaceRow("Spacing.xs", DesignTokens.Spacing.xs)
            spaceRow("Spacing.sm", DesignTokens.Spacing.sm)
            spaceRow("Spacing.md", DesignTokens.Spacing.md)
            spaceRow("Spacing.lg", DesignTokens.Spacing.lg)
            spaceRow("Spacing.xl", DesignTokens.Spacing.xl)
            spaceRow("Spacing.xxl", DesignTokens.Spacing.xxl)
        }
    }

    private var radii: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionTitle("Radii")
            HStack(spacing: DesignTokens.Spacing.md) {
                radiusSample("Radius.sm", DesignTokens.Radius.sm)
                radiusSample("Radius.md", DesignTokens.Radius.md)
                radiusSample("Radius.lg", DesignTokens.Radius.lg)
            }
        }
    }

    private var buttons: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionTitle("Button")
            stateLabel("Prominent")
            Button("Organize") {}
                .buttonStyle(GrabbitButtonStyle(prominent: true))
            stateLabel("Quiet")
            Button("Dismiss") {}
                .buttonStyle(GrabbitButtonStyle())
            stateLabel("Pressed")
            GrabbitButtonFace(prominent: true, pressed: true) {
                Text("Organize")
            }
            GrabbitButtonFace(pressed: true) {
                Text("Dismiss")
            }
            stateLabel("Disabled")
            Button("Organize") {}
                .buttonStyle(GrabbitButtonStyle(prominent: true))
                .disabled(true)
            Button("Dismiss") {}
                .buttonStyle(GrabbitButtonStyle())
                .disabled(true)
        }
    }

    private var topBar: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionTitle("Top bar")
            GrabbitTopBar(title: "Grabbit") {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("Settings")
            } trailing: {
                Text("Select")
                    .font(DesignTokens.Typography.font(size: 15, weight: .regular))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .padding(.trailing, DesignTokens.Spacing.md)
                    .frame(minHeight: 44)
            }
        }
    }

    private var addButton: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionTitle("Add button")
            GrabbitAddButtonLabel()
        }
    }

    private var toolRail: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionTitle("Tool rail")
            stateLabel(selectedTool == "spotlight" ? "Spotlight selected" : "Select selected")
            GrabbitToolRail(
                items: [
                    GrabbitToolItem(id: "select", title: "Select", symbol: "lasso"),
                    GrabbitToolItem(id: "spotlight", title: "Spotlight", symbol: "squareshape.dotted.squareshape"),
                    GrabbitToolItem(id: "crop", title: "Crop", symbol: "crop"),
                ],
                selectedID: selectedTool,
                onSelect: { selectedTool = $0 }
            )
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(DesignTokens.Typography.title)
            .foregroundStyle(DesignTokens.Color.textPrimary)
    }

    private func stateLabel(_ title: String) -> some View {
        Text(title)
            .font(DesignTokens.Typography.caption)
            .foregroundStyle(DesignTokens.Color.textSecondary)
    }

    private func ramp(_ name: String, values: [UInt32]) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text(name)
                .font(DesignTokens.Typography.label)
                .foregroundStyle(DesignTokens.Color.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                        VStack(spacing: DesignTokens.Spacing.xs) {
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                                .fill(Color(hex: value))
                                .frame(width: 56, height: 56)
                                .overlay {
                                    RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                                        .stroke(DesignTokens.Color.separator, lineWidth: 1)
                                }
                            Text("\(index)")
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(DesignTokens.Color.textSecondary)
                            Text(hex(value))
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(DesignTokens.Color.textTertiary)
                        }
                    }
                }
            }
        }
    }

    private func swatch(_ name: String, _ color: Color) -> some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                .fill(color)
                .frame(width: 44, height: 44)
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                        .stroke(DesignTokens.Color.separator, lineWidth: 1)
                }
            Text(name)
                .font(DesignTokens.Typography.label)
                .foregroundStyle(DesignTokens.Color.textPrimary)
        }
    }

    private func typeRow(_ name: String, _ font: Font, _ sample: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            Text(name)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Color.textSecondary)
            Text(sample)
                .font(font)
                .foregroundStyle(DesignTokens.Color.textPrimary)
        }
    }

    private func spaceRow(_ name: String, _ value: CGFloat) -> some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                .fill(DesignTokens.Color.primary)
                .frame(width: value, height: 16)
            Text("\(name)  \(Int(value))")
                .font(DesignTokens.Typography.label)
                .foregroundStyle(DesignTokens.Color.textPrimary)
        }
    }

    private func radiusSample(_ name: String, _ value: CGFloat) -> some View {
        VStack(spacing: DesignTokens.Spacing.xs) {
            RoundedRectangle(cornerRadius: value, style: .continuous)
                .fill(DesignTokens.Color.surface)
                .frame(width: 72, height: 72)
                .overlay {
                    RoundedRectangle(cornerRadius: value, style: .continuous)
                        .stroke(DesignTokens.Color.separator, lineWidth: 1)
                }
            Text(name)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Color.textSecondary)
            Text("\(Int(value))")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Color.textTertiary)
        }
    }

    private func hex(_ value: UInt32) -> String {
        String(format: "#%06X", value)
    }
}

#Preview {
    let _ = DesignTokens.Typography.registerBundledFonts()
    NavigationStack {
        ComponentsView()
    }
}
