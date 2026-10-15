//
//  GrabbitToolRail.swift
//  Grabbit
//

import SwiftUI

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

struct GrabbitToolRail<Trailing: View>: View {
    var items: [GrabbitToolItem]
    var selectedID: String?
    var onSelect: (String) -> Void
    private var trailing: Trailing

    init(
        items: [GrabbitToolItem],
        selectedID: String?,
        onSelect: @escaping (String) -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.items = items
        self.selectedID = selectedID
        self.onSelect = onSelect
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let selected = item.id == selectedID
                Button {
                    onSelect(item.id)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 16, weight: .semibold))
                        Text(item.title)
                            .font(DesignTokens.Typography.caption)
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
}

extension GrabbitToolRail where Trailing == EmptyView {
    init(items: [GrabbitToolItem], selectedID: String?, onSelect: @escaping (String) -> Void) {
        self.init(items: items, selectedID: selectedID, onSelect: onSelect, trailing: { EmptyView() })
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
