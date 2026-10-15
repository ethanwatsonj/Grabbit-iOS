//
//  CursorStyleShimmerText.swift
//  Grabbit
//
//  Glyph-shaped sheen used while Auto Organize is reading a capture.
//

import SwiftUI

struct CursorStyleShimmerText: View {
    let text: String
    var isShimmering: Bool = true
    var font: Font = .system(size: 15, weight: .regular)
    var baseColor: Color = DesignTokens.Color.textSecondary
    var highlightColor: Color = DesignTokens.Color.textPrimary
    var idleColor: Color? = nil
    var lineLimit: Int? = 2
    var truncationMode: Text.TruncationMode = .middle
    var voiceOverLabel: String? = nil

    private static let cycle: TimeInterval = 1.7

    var body: some View {
        let label = Text(text)
            .font(font)
            .lineLimit(lineLimit)
            .truncationMode(truncationMode)

        label
            .foregroundStyle(isShimmering ? baseColor : (idleColor ?? highlightColor))
            .overlay {
                if isShimmering {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let phase = CGFloat(
                            context.date.timeIntervalSinceReferenceDate
                                .truncatingRemainder(dividingBy: Self.cycle) / Self.cycle
                        )
                        let center = phase * 1.6 - 0.3
                        label
                            .foregroundStyle(highlightColor)
                            .mask {
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0),
                                        .init(color: .white.opacity(0.35), location: 0.35),
                                        .init(color: .white, location: 0.5),
                                        .init(color: .white.opacity(0.35), location: 0.65),
                                        .init(color: .clear, location: 1),
                                    ],
                                    startPoint: UnitPoint(x: center - 0.45, y: 0.5),
                                    endPoint: UnitPoint(x: center + 0.45, y: 0.5)
                                )
                            }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(isShimmering ? (voiceOverLabel ?? text) : text)
    }
}
