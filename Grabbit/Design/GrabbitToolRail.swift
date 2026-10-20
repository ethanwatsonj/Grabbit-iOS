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

enum GrabbitToolDragPhase {
    case changed
    case ended
}

enum GrabbitToolRailChrome {
    /// Compact floating pill (design-system / overlays).
    case floating
    /// Edge-to-edge bar docked to the bottom of the screen.
    case bottomBar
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
    /// Tools that can be dragged in the `annotationStage` coordinate space. A completed drag does not also fire `onSelect`.
    var dragIDs: Set<String> = []
    var onDrag: ((String, GrabbitToolDragPhase, CGPoint) -> Void)?
    var chrome: GrabbitToolRailChrome
    private var trailing: Trailing
    @State private var consumedLongPressID: String?
    @State private var consumedDragID: String?
    @State private var liftedID: String?

    init(
        items: [GrabbitToolItem],
        selectedID: String?,
        onSelect: @escaping (String) -> Void,
        onLongPress: ((String) -> Void)? = nil,
        longPressID: String? = nil,
        dragIDs: Set<String> = [],
        onDrag: ((String, GrabbitToolDragPhase, CGPoint) -> Void)? = nil,
        chrome: GrabbitToolRailChrome = .floating,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.items = items
        self.selectedID = selectedID
        self.onSelect = onSelect
        self.onLongPress = onLongPress
        self.longPressID = longPressID
        self.dragIDs = dragIDs
        self.onDrag = onDrag
        self.chrome = chrome
        self.trailing = trailing()
    }

    var body: some View {
        Group {
            switch chrome {
            case .floating:
                floatingChrome
            case .bottomBar:
                bottomBarChrome
            }
        }
    }

    private var floatingChrome: some View {
        toolRow(spacing: dragIDs.isEmpty ? 2 : 8, expandsTools: false)
            .padding(Self.inset)
            .background {
                RoundedRectangle(cornerRadius: Self.shellRadius, style: .continuous)
                    .fill(DesignTokens.Color.surface)
                    .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
            }
    }

    private var bottomBarChrome: some View {
        toolRow(spacing: 0, expandsTools: true)
            .padding(.horizontal, DesignTokens.Spacing.sm)
            .padding(.top, Self.inset)
            .padding(.bottom, Self.inset)
            .frame(maxWidth: .infinity)
            .background {
                DesignTokens.Color.surface
                    .ignoresSafeArea(edges: .bottom)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(DesignTokens.Color.separator)
                            .frame(height: 1)
                            .opacity(0.9)
                    }
            }
    }

    @ViewBuilder
    private func toolRow(spacing: CGFloat, expandsTools: Bool) -> some View {
        HStack(spacing: spacing) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if showsChipDivider(before: index) {
                    Capsule()
                        .fill(DesignTokens.Color.separator)
                        .frame(width: 1, height: 28)
                        .padding(.horizontal, 2)
                }
                if expandsTools {
                    toolControl(item)
                        .frame(maxWidth: .infinity)
                } else {
                    toolControl(item)
                }
            }
            trailing
        }
    }

    private func toolControl(_ item: GrabbitToolItem) -> some View {
        let selected = item.id == selectedID
        let draggable = dragIDs.contains(item.id)
        let lifted = liftedID == item.id
        return Button {
            if consumedLongPressID == item.id {
                consumedLongPressID = nil
                return
            }
            if consumedDragID == item.id {
                consumedDragID = nil
                return
            }
            onSelect(item.id)
        } label: {
            Group {
                if draggable {
                    dragChip(item, lifted: lifted)
                } else {
                    labeledTool(item, selected: selected)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected && !draggable ? .isSelected : [])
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
        .simultaneousGesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .named("annotationStage"))
                .onChanged { value in
                    guard dragIDs.contains(item.id) else { return }
                    if liftedID != item.id {
                        liftedID = item.id
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    onDrag?(item.id, .changed, value.location)
                }
                .onEnded { value in
                    guard dragIDs.contains(item.id) else { return }
                    liftedID = nil
                    consumedDragID = item.id
                    onDrag?(item.id, .ended, value.location)
                }
        )
    }

    private func showsChipDivider(before index: Int) -> Bool {
        guard index > 0, !dragIDs.isEmpty else { return false }
        let previous = dragIDs.contains(items[index - 1].id)
        let current = dragIDs.contains(items[index].id)
        return previous != current
    }

    /// Icon-only mode button. Title stays on accessibilityLabel.
    private func labeledTool(_ item: GrabbitToolItem, selected: Bool) -> some View {
        Image(systemName: item.symbol)
            .font(.system(size: 17, weight: .semibold))
            .frame(width: Self.chipSide, height: Self.chipSide)
            .foregroundStyle(selected ? DesignTokens.Color.textOnPrimary : DesignTokens.Color.textPrimary)
            .background(
                selected ? DesignTokens.Color.primary : Color.clear,
                in: RoundedRectangle(cornerRadius: Self.itemRadius, style: .continuous)
            )
    }

    /// Icon-only drag handle. Same hit target as before; no disc behind the symbol.
    private func dragChip(_ item: GrabbitToolItem, lifted: Bool) -> some View {
        Image(systemName: item.symbol)
            .font(.system(size: 17, weight: .semibold))
            .frame(width: Self.chipSide, height: Self.chipSide)
            .foregroundStyle(DesignTokens.Color.textPrimary)
            .scaleEffect(lifted ? 0.9 : 1)
            .opacity(lifted ? 0.35 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: lifted)
    }

    private static var itemRadius: CGFloat { DesignTokens.Radius.md }
    private static var inset: CGFloat { 6 }
    private static var shellRadius: CGFloat { itemRadius + inset }
    /// Shared hit target so every tool occupies the same box, centered.
    private static var chipSide: CGFloat { 44 }
}

extension GrabbitToolRail where Trailing == EmptyView {
    init(
        items: [GrabbitToolItem],
        selectedID: String?,
        onSelect: @escaping (String) -> Void,
        onLongPress: ((String) -> Void)? = nil,
        longPressID: String? = nil,
        dragIDs: Set<String> = [],
        onDrag: ((String, GrabbitToolDragPhase, CGPoint) -> Void)? = nil,
        chrome: GrabbitToolRailChrome = .floating
    ) {
        self.init(
            items: items,
            selectedID: selectedID,
            onSelect: onSelect,
            onLongPress: onLongPress,
            longPressID: longPressID,
            dragIDs: dragIDs,
            onDrag: onDrag,
            chrome: chrome,
            trailing: { EmptyView() }
        )
    }
}

#Preview {
    let _ = DesignTokens.Typography.registerBundledFonts()
    VStack(spacing: 24) {
        GrabbitToolRail(
            items: [
                GrabbitToolItem(id: "crop", title: "Crop", symbol: "crop"),
                GrabbitToolItem(id: "spotlight", title: "Spotlight", symbol: "squareshape.dotted.squareshape"),
                GrabbitToolItem(id: "emoji", title: "Sticker", symbol: "face.smiling"),
                GrabbitToolItem(id: "text", title: "Text", symbol: "textformat"),
            ],
            selectedID: "crop",
            onSelect: { _ in },
            dragIDs: ["spotlight", "emoji", "text"],
            chrome: .bottomBar
        )
    }
    .frame(maxHeight: .infinity, alignment: .bottom)
    .background(DesignTokens.Color.background)
}
