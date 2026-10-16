//
//  GrabbitToolRail.swift
//  Grabbit
//

import SwiftUI
import UIKit

nonisolated struct GrabbitToolItem: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var symbol: String

    init(id: String, title: String, symbol: String) {
        self.id = id
        self.title = title
        self.symbol = symbol
    }

    init(_ tool: AnnotationTool) {
        self.init(id: tool.rawValue, title: tool.title, symbol: tool.symbol)
    }
}

struct GrabbitToolFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

struct GrabbitToolRail<Trailing: View>: View {
    var items: [GrabbitToolItem]
    var selectedID: String?
    var onSelect: (String) -> Void
    var onLongPress: ((String) -> Void)?
    /// Tool that opens its options on press-and-hold. Other tools stay tap-only.
    var longPressID: String?
    private var trailing: Trailing
    @State private var consumedLongPressID: String?

    init(
        items: [GrabbitToolItem],
        selectedID: String?,
        onSelect: @escaping (String) -> Void,
        onLongPress: ((String) -> Void)? = nil,
        longPressID: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.items = items
        self.selectedID = selectedID
        self.onSelect = onSelect
        self.onLongPress = onLongPress
        self.longPressID = longPressID
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let selected = item.id == selectedID
                Button {
                    if consumedLongPressID == item.id {
                        consumedLongPressID = nil
                        return
                    }
                    onSelect(item.id)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: Self.iconSide, height: Self.iconSide)
                        Text(item.title)
                            .font(DesignTokens.Typography.caption)
                            .lineLimit(1)
                    }
                    .frame(minWidth: 64, minHeight: 44)
                    .foregroundStyle(selected ? DesignTokens.Color.textOnPrimary : DesignTokens.Color.textPrimary)
                    .background(
                        selected ? DesignTokens.Color.primary : Color.clear,
                        in: RoundedRectangle(cornerRadius: Self.itemRadius, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .background {
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: GrabbitToolFrameKey.self,
                            value: [item.id: geo.frame(in: .named("annotationStage"))]
                        )
                    }
                }
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.4).onEnded { _ in
                        guard item.id == longPressID else { return }
                        consumedLongPressID = item.id
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onLongPress?(item.id)
                    }
                )
            }
            trailing
        }
        .padding(Self.inset)
        .background {
            RoundedRectangle(cornerRadius: Self.shellRadius, style: .continuous)
                .fill(DesignTokens.Color.surface)
                .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
        }
    }

    private static var itemRadius: CGFloat { DesignTokens.Radius.md }
    private static var inset: CGFloat { 6 }
    private static var shellRadius: CGFloat { itemRadius + inset }
    /// Shared slot so every symbol occupies the same box, centered.
    private static var iconSide: CGFloat { 24 }
}

extension GrabbitToolRail where Trailing == EmptyView {
    init(
        items: [GrabbitToolItem],
        selectedID: String?,
        onSelect: @escaping (String) -> Void,
        onLongPress: ((String) -> Void)? = nil,
        longPressID: String? = nil
    ) {
        self.init(
            items: items,
            selectedID: selectedID,
            onSelect: onSelect,
            onLongPress: onLongPress,
            longPressID: longPressID,
            trailing: { EmptyView() }
        )
    }
}

#Preview {
    let _ = DesignTokens.Typography.registerBundledFonts()
    GrabbitToolRail(
        items: [
            GrabbitToolItem(id: "select", title: "Select", symbol: "lasso"),
            GrabbitToolItem(id: "spotlight", title: "Spotlight", symbol: "squareshape.dotted.squareshape"),
        ],
        selectedID: "spotlight",
        onSelect: { _ in }
    )
    .padding()
    .background(DesignTokens.Color.background)
}
