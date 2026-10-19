//
//  TidyEngineView.swift
//  Grabbit
//

import SwiftUI

struct TidyEngineView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxl) {
                suggestionFlow
                finalizeFlow
            }
            .padding(DesignTokens.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DesignTokens.Color.background)
        .navigationTitle("How Tidy works")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var suggestionFlow: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            header(
                title: "How Tidy picks a suggestion",
                subtitle: "Cache, then one model"
            )
            legend

            flowCard(index: "1", title: "Capture", lines: ["Screenshot or recording still"])
            connector
            flowCard(index: "2", title: "Read the screen", lines: [
                "Four OCR bands",
                "960 px fast, else 1600",
            ])
            connector
            flowCard(
                index: "3",
                title: "Saved mapping",
                lines: [
                    "First 240 OCR characters",
                    "Confidence at least 0.5",
                    "Brand must still match",
                ],
                tone: .mapping
            )
            connector

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                flowCard(
                    index: "4a",
                    title: "Gemini",
                    lines: [
                        "Key saved and Gemini selected",
                        "2.5 Flash, then Flash-Lite",
                        "A miss continues to rules",
                    ],
                    tone: .model
                )
                flowCard(
                    index: "4b",
                    title: "Apple FM",
                    lines: [
                        "On device when Gemini is off",
                        "Retry if name quotes screen",
                        "A miss stops with no suggestion",
                    ],
                    tone: .model
                )
                flowCard(index: "4c", title: "OCR rules", lines: [
                    "Heading and scene phrases",
                    "Runs when no model is available",
                    "Also runs after a Gemini miss",
                ])
            }

            connector
            flowCard(index: "5", title: "Finalize", lines: ["Existing folder, unique name"])
            connector

            HStack(alignment: .top, spacing: DesignTokens.Spacing.md) {
                flowCard(index: nil, title: "Suggestion", lines: ["Project, filename, or both"])
                flowCard(index: nil, title: "No suggestion", lines: ["Set the project by hand"])
            }

            Text("Accept stores this fingerprint")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Color.textSecondary)
        }
    }

    private var finalizeFlow: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            header(title: "What finalize keeps", subtitle: "Existing folder, real name")
            flowCard(index: "1", title: "People check", lines: [
                "Keep for a call or face",
                "Else swap brand or clear",
            ])
            connector
            flowCard(index: "2", title: "Folder match", lines: [
                "Match score at least 0.75",
                "Exact, contained, or shared tokens",
                "Phone screens use Mobile UI",
                "Never creates a new folder",
            ])
            connector
            flowCard(index: "3", title: "Filename", lines: [
                "Model title stays proposed",
                "Rules use scene, then heading",
                "Drops chrome and project echo",
            ])
            connector
            flowCard(index: "4", title: "Uniqueness", lines: [
                "Sibling clash adds 2, or thumbnail",
                "Current name drops the rename",
            ])
        }
    }

    private var legend: some View {
        HStack(spacing: DesignTokens.Spacing.lg) {
            legendItem(tone: .mapping, label: "Saved mapping")
            legendItem(tone: .model, label: "Model")
        }
    }

    private func header(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            Text(title)
                .font(DesignTokens.Typography.title)
                .foregroundStyle(DesignTokens.Color.textPrimary)
            Text(subtitle)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Color.textSecondary)
        }
    }

    private func legendItem(tone: CardTone, label: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                .fill(tone.fill)
                .frame(width: 12, height: 12)
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                        .strokeBorder(tone.border, lineWidth: 1)
                }
            Text(label)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Color.textSecondary)
        }
    }

    private var connector: some View {
        RoundedRectangle(cornerRadius: 0.5, style: .continuous)
            .fill(DesignTokens.Color.separator)
            .frame(width: 1, height: 16)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }

    private func flowCard(index: String?, title: String, lines: [String], tone: CardTone = .neutral) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            if let index {
                Text(index)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
            }
            Text(title)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Color.textPrimary)
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DesignTokens.Spacing.md)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous)
                .strokeBorder(tone.border, lineWidth: 1)
        }
    }
}

private enum CardTone {
    case neutral
    case mapping
    case model

    var fill: Color {
        switch self {
        case .neutral:
            DesignTokens.Color.surface
        case .mapping:
            Color(hex: DesignTokens.Palette.grape, alpha: 0.16)
        case .model:
            Color(hex: DesignTokens.Palette.blue[2], alpha: 0.28)
        }
    }

    var border: Color {
        switch self {
        case .neutral:
            DesignTokens.Color.separator
        case .mapping:
            Color(hex: DesignTokens.Palette.grape, alpha: 0.55)
        case .model:
            Color(hex: DesignTokens.Palette.blue[4])
        }
    }
}
