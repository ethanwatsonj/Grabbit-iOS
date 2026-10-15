//
//  SpotlightSettingsPanel.swift
//  Grabbit
//

import SwiftUI

struct SpotlightSettingsPanel: View {
    @Binding var dimOpacity: CGFloat
    @Binding var blurRadius: CGFloat
    var affectsAll: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if affectsAll {
                Text("Effects apply to all spotlights")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
            }
            metricRow(title: "Darkness", value: "\(Int((dimOpacity * 100).rounded()))%") {
                SpotlightNotchControl(notches: SpotlightMetrics.dimNotches, value: $dimOpacity)
            }
            metricRow(title: "Blurriness", value: "\(Int(blurRadius.rounded()))") {
                SpotlightNotchControl(notches: SpotlightMetrics.blurNotches, value: $blurRadius)
            }
        }
        .padding(12)
        .frame(width: 240)
        .background(DesignTokens.Color.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
    }

    private func metricRow<Control: View>(title: String, value: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(DesignTokens.Typography.label)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                Spacer(minLength: 8)
                Text(value)
                    .font(DesignTokens.Typography.label)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .monospacedDigit()
            }
            control()
        }
    }
}

private struct SpotlightNotchControl: View {
    var notches: [CGFloat]
    @Binding var value: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let segment = proxy.size.width / CGFloat(max(notches.count, 1))
            let index = SpotlightMetricsIndex(notches: notches, value: value)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(DesignTokens.Color.textPrimary.opacity(0.08))
                Capsule()
                    .fill(DesignTokens.Color.primary)
                    .padding(2)
                    .frame(width: max(segment - 4, 4))
                    .offset(x: segment * CGFloat(index) + 2)
                    .animation(.spring(duration: 0.28, bounce: 0.2), value: index)
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let fraction = min(max(drag.location.x / proxy.size.width, 0), 0.999)
                        let next = min(max(Int(fraction * CGFloat(notches.count)), 0), notches.count - 1)
                        let notch = notches[next]
                        if notch != value { value = notch }
                    }
            )
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityValue(Text("\(indexLabel)"))
        .accessibilityAdjustableAction { direction in
            let index = SpotlightMetricsIndex(notches: notches, value: value)
            switch direction {
            case .increment:
                let next = min(index + 1, notches.count - 1)
                value = notches[next]
            case .decrement:
                let next = max(index - 1, 0)
                value = notches[next]
            @unknown default:
                break
            }
        }
    }

    private var indexLabel: String {
        let index = SpotlightMetricsIndex(notches: notches, value: value)
        return "\(index + 1) of \(notches.count)"
    }
}

private func SpotlightMetricsIndex(notches: [CGFloat], value: CGFloat) -> Int {
    notches.enumerated().min { abs($0.element - value) < abs($1.element - value) }?.offset ?? 0
}
