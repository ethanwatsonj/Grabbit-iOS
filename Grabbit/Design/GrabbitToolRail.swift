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
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.items = items
        self.selectedID = selectedID
        self.onSelect = onSelect
        self.onLongPress = onLongPress
        self.longPressID = longPressID
        self.dragIDs = dragIDs
        self.onDrag = onDrag
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: dragIDs.isEmpty ? 2 : 8) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if showsChipDivider(before: index) {
                    Capsule()
                        .fill(DesignTokens.Color.separator)
                        .frame(width: 1, height: 28)
                        .padding(.horizontal, 2)
                }
                toolControl(item)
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

    /// A labeled mode button. Reads as something you tap to activate.
    private func labeledTool(_ item: GrabbitToolItem, selected: Bool) -> some View {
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

    /// A separate disc you can pick up. The tray stays a capsule; each asset is its own circle.
    private func dragChip(_ item: GrabbitToolItem, lifted: Bool) -> some View {
        Image(systemName: item.symbol)
            .font(.system(size: 17, weight: .semibold))
            .frame(width: Self.chipSide, height: Self.chipSide)
            .foregroundStyle(DesignTokens.Color.textPrimary)
            .background(Self.chipFill, in: Circle())
            .shadow(color: .black.opacity(lifted ? 0 : 0.14), radius: lifted ? 0 : 5, y: lifted ? 0 : 2)
            .scaleEffect(lifted ? 0.9 : 1)
            .opacity(lifted ? 0.35 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: lifted)
    }

    private static var itemRadius: CGFloat { DesignTokens.Radius.md }
    private static var inset: CGFloat { 6 }
    private static var shellRadius: CGFloat { itemRadius + inset }
    /// Shared slot so every symbol occupies the same box, centered.
    private static var iconSide: CGFloat { 24 }
    /// Disc diameter for assets that drag onto the canvas.
    private static var chipSide: CGFloat { 44 }
    /// One step off the tray so each circle reads as its own object.
    private static var chipFill: Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark
                ? DesignTokens.Palette.neutral[7]
                : DesignTokens.Palette.neutral[2]
            let red = CGFloat((hex >> 16) & 0xFF) / 255
            let green = CGFloat((hex >> 8) & 0xFF) / 255
            let blue = CGFloat(hex & 0xFF) / 255
            return UIColor(red: red, green: green, blue: blue, alpha: 1)
        })
    }
}

extension GrabbitToolRail where Trailing == EmptyView {
    init(
        items: [GrabbitToolItem],
        selectedID: String?,
        onSelect: @escaping (String) -> Void,
        onLongPress: ((String) -> Void)? = nil,
        longPressID: String? = nil,
        dragIDs: Set<String> = [],
        onDrag: ((String, GrabbitToolDragPhase, CGPoint) -> Void)? = nil
    ) {
        self.init(
            items: items,
            selectedID: selectedID,
            onSelect: onSelect,
            onLongPress: onLongPress,
            longPressID: longPressID,
            dragIDs: dragIDs,
            onDrag: onDrag,
            trailing: { EmptyView() }
        )
    }
}

#Preview {
    let _ = DesignTokens.Typography.registerBundledFonts()
    VStack(spacing: 24) {
        GrabbitToolRail(
            items: [
                GrabbitToolItem(id: "select", title: "Select", symbol: "lasso"),
                GrabbitToolItem(id: "spotlight", title: "Spotlight", symbol: "squareshape.dotted.squareshape"),
            ],
            selectedID: "spotlight",
            onSelect: { _ in }
        )
        GrabbitToolRail(
            items: [
                GrabbitToolItem(id: "crop", title: "Crop", symbol: "crop"),
                GrabbitToolItem(id: "select", title: "Select", symbol: "lasso"),
                GrabbitToolItem(id: "spotlight", title: "Spotlight", symbol: "squareshape.dotted.squareshape"),
                GrabbitToolItem(id: "emoji", title: "Sticker", symbol: "face.smiling"),
                GrabbitToolItem(id: "text", title: "Text", symbol: "textformat"),
            ],
            selectedID: "select",
            onSelect: { _ in },
            dragIDs: ["spotlight", "emoji", "text"]
        )
    }
    .padding()
    .background(DesignTokens.Color.background)
}
