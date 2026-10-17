//
//  LibraryZoom.swift
//  Grabbit
//
//  Pinch steps between 1, 2, and 3 columns. Each step relayouts instantly, then one transform
//  carries the focus card from its old frame into its new slot.
//

import SwiftUI

enum LibraryDensity: Equatable {
    case single
    case pair
    case triple

    var columnCount: Int {
        switch self {
        case .single: 1
        case .pair: 2
        case .triple: 3
        }
    }

    var showsCaption: Bool { self != .triple }

    /// Spread zooms toward fewer, larger cards. Pinch zooms toward the dense grid.
    func stepped(byMagnification scale: CGFloat) -> LibraryDensity? {
        if scale > 1.15 {
            switch self {
            case .triple: return .pair
            case .pair: return .single
            case .single: return nil
            }
        }
        if scale < 0.87 {
            switch self {
            case .single: return .pair
            case .pair: return .triple
            case .triple: return nil
            }
        }
        return nil
    }

    /// Small give past the last step so the pinch still answers at 1-up and 3-up.
    static func edgeStretch(_ density: LibraryDensity, ratio: CGFloat) -> CGFloat {
        let limit: CGFloat = 0.03
        let resistance: CGFloat = 0.15
        switch density {
        case .single where ratio > 1:
            return 1 + min(limit, (ratio - 1) * resistance)
        case .triple where ratio < 1:
            return 1 - min(limit, (1 - ratio) * resistance)
        default:
            return 1
        }
    }
}

enum LibraryGridMetrics {
    static let margin = DesignTokens.Spacing.md
    static let spacing = DesignTokens.Spacing.sm

    /// Where card `index` lands once its row is scrolled to the top of the viewport.
    /// `viewport.width` already excludes the content margins. Pass `topPadding` when the first
    /// row stays at the true content top (grid padding), otherwise `0` for a mid-list pin.
    static func slotFrame(
        index: Int,
        columns: Int,
        viewport: LibraryScrollTracker.Viewport,
        topPadding: CGFloat = 0
    ) -> CGRect {
        let columns = max(columns, 1)
        let usable = viewport.width - spacing * CGFloat(columns - 1)
        let width = max(usable / CGFloat(columns), 1)
        let column = CGFloat(index % columns)
        return CGRect(
            x: column * (width + spacing),
            y: topPadding,
            width: width,
            height: width
        )
    }

    static func sameSlot(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 0.5 && abs(a.minY - b.minY) <= 0.5 && abs(a.width - b.width) <= 0.5
    }
}

/// Plain reference so per-frame scroll and geometry writes never invalidate the library view.
final class LibraryScrollTracker {
    /// Visible size inside the content margins and insets. `.scrollView` y = 0 is the top of that region, under any glass header.
    nonisolated struct Viewport: Equatable {
        var width: CGFloat = 0
        var height: CGFloat = 0
        /// Leading margin and top inset: where `.scrollView` (0, 0) sits in the scroll view's own frame.
        var origin: CGPoint = .zero

        func frameRect(_ rect: CGRect) -> CGRect {
            rect.offsetBy(dx: origin.x, dy: origin.y)
        }
    }

    var viewport = Viewport()
    var visibleIDs: Set<UUID> = []
    /// Card frames in the scroll view's visible coordinate space.
    var frames: [UUID: CGRect] = [:]
    var pendingFocusID: UUID?
    var predictedFocusFrame: CGRect?
    /// Last step's focus card, reused while it stays in the top row.
    var zoomAnchorID: UUID?
    /// A column change can mount a card's new instance before the old one disappears, so presence is counted.
    private var mounted: [UUID: Int] = [:]

    func cardAppeared(_ id: UUID) {
        mounted[id, default: 0] += 1
    }

    func cardDisappeared(_ id: UUID) {
        let count = (mounted[id] ?? 1) - 1
        if count > 0 {
            mounted[id] = count
        } else {
            mounted[id] = nil
            frames[id] = nil
        }
    }

    /// Frame of a mounted card that is on screen, else nil.
    func onScreenFrame(_ id: UUID) -> CGRect? {
        guard mounted[id] != nil, let frame = frames[id] else { return nil }
        guard frame.midY > 0, frame.minY < viewport.height else { return nil }
        return frame
    }
}

/// Start of a zoom step, in the scroll view's own frame coordinates.
nonisolated struct LibraryZoomTransform: Equatable, Sendable {
    /// Neighbors start dim so the eye follows the focus card, then fade up as the grid settles.
    static let companionOpacity: Double = 0.3

    /// Focus card's frame before the step.
    let source: CGRect
    /// Focus card's slot in the new layout. The scale pivots here.
    let destination: CGRect

    init(from source: CGRect, to destination: CGRect) {
        self.source = source
        self.destination = destination
    }

    var scale: CGFloat {
        let value = source.width / max(destination.width, 1)
        return value.isFinite && value > 0 ? value : 1
    }

    func retargeted(to destination: CGRect) -> LibraryZoomTransform {
        LibraryZoomTransform(from: source, to: destination)
    }
}

/// Scales the rendered viewport about the focus card's new slot and draws that slot at `anchor`.
/// At `scale` 1 with `anchor == pivot` this is the identity, so springing those two values settles the grid.
struct LibraryZoomEffect: GeometryEffect {
    var scale: CGFloat
    var anchor: CGPoint
    var pivot: CGPoint

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(scale, AnimatablePair(anchor.x, anchor.y)) }
        set {
            scale = newValue.first
            anchor = CGPoint(x: newValue.second.first, y: newValue.second.second)
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(
            CGAffineTransform(translationX: anchor.x, y: anchor.y)
                .scaledBy(x: scale, y: scale)
                .translatedBy(x: -pivot.x, y: -pivot.y)
        )
    }
}

extension View {
    /// Neighbors dim while the focus card leads the zoom. A cell still at the previous column width is left over from the
    /// old layout for a frame or two, so it stays hidden rather than overlapping its replacement.
    func libraryZoomCompanion(_ zoom: LibraryZoomTransform?, isFocus: Bool, animation: Animation?) -> some View {
        self.animation(animation) { content in
            content.visualEffect { content, proxy in
                let opacity: Double
                if let zoom, !isFocus {
                    let current = abs(proxy.size.width - zoom.destination.width) <= 0.5
                    opacity = current ? LibraryZoomTransform.companionOpacity : 0
                } else {
                    opacity = 1
                }
                return content.opacity(opacity)
            }
        }
    }

    /// One transform for the whole viewport, so every visible card moves as one surface.
    /// Clipping first keeps the lazy grid's cached off-screen cells, which can hold stale slots, out of view while zooming in.
    /// Clip to layout bounds (not `ignoresSafeArea` masks): those can make ScrollView pick up an extra
    /// top content inset after a column change, leaving a header-sized gap under the chips.
    /// Glass already draws under the frosted header via `safeAreaInset`, so bounds include that region.
    /// `animation` is scoped to the transform: the grid's own late layout fixes must not slide with the spring.
    func libraryZoom(_ zoom: LibraryZoomTransform?, pivot: CGPoint, animation: Animation?) -> some View {
        clipped()
            .animation(animation) { content in
                content.modifier(LibraryZoomEffect(
                    scale: zoom?.scale ?? 1,
                    anchor: zoom?.source.origin ?? pivot,
                    pivot: pivot
                ))
            }
            .clipped()
    }
}
