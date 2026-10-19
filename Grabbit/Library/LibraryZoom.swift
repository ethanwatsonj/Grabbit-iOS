//
//  LibraryZoom.swift
//  Grabbit
//
//  Pinch steps between 1, 2, and 3 columns. Each card flies from its old on-screen rect
//  to its new slot. One pinch takes one step.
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

    /// Vertical gap between rows. One per row is two steps above the base gap; two per row is one step above.
    var rowSpacing: CGFloat {
        switch self {
        case .single: DesignTokens.Spacing.lg
        case .pair: DesignTokens.Spacing.md
        case .triple: LibraryGridMetrics.spacing
        }
    }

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

    /// A few percent of live scale before the step commits, so the grid follows the fingers.
    /// Past the last step the give stays smaller, matching the old edge rubber-band.
    static func fingerScale(_ density: LibraryDensity, ratio: CGFloat) -> CGFloat {
        let atEnd: Bool = switch density {
        case .single: ratio > 1
        case .triple: ratio < 1
        case .pair: false
        }
        let limit: CGFloat = atEnd ? 0.03 : 0.04
        let resistance: CGFloat = atEnd ? 0.15 : 0.22
        if ratio > 1 {
            return 1 + min(limit, (ratio - 1) * resistance)
        }
        if ratio < 1 {
            return 1 - min(limit, (1 - ratio) * resistance)
        }
        return 1
    }
}

enum LibraryGridMetrics {
    static let margin = DesignTokens.Spacing.md
    static let spacing = DesignTokens.Spacing.sm
}

/// Plain reference so per-frame scroll and geometry writes never invalidate the library view.
final class LibraryScrollTracker {
    /// Visible size inside the content margins and insets. `.scrollView` y = 0 is the top of that region, under any glass header.
    nonisolated struct Viewport: Equatable {
        var width: CGFloat = 0
        var height: CGFloat = 0
        /// Leading margin and top inset: where `.scrollView` (0, 0) sits in the scroll view's own frame.
        var origin: CGPoint = .zero
        var contentOffsetY: CGFloat = 0
        var contentHeight: CGFloat = 0
    }

    var viewport = Viewport()
    var visibleIDs: Set<UUID> = []
    /// Coalesces visibility changes so thumbnail warming runs once per turn, not once per card.
    private var warmScheduled = false
    /// Card frames in the scroll view's visible coordinate space.
    var frames: [UUID: CGRect] = [:]
    /// Focus card kept across steps while it stays on screen.
    var zoomAnchorID: UUID?
    /// Set for the step that is waiting on the new layout before the flight can start.
    var holdFocusID: UUID?
    var holdCenterY: CGFloat = 0
    var holdWidth: CGFloat = 0
    var holdContentHeight: CGFloat = 0
    var holdCorrected = false
    /// True once the spring (or the Reduce Motion snap) has been committed for this step.
    var flightStarted = false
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
            visibleIDs.remove(id)
        }
    }

    /// Records a threshold crossing. True when the caller should warm thumbnails on the next turn.
    func noteVisibility(_ id: UUID, isVisible: Bool) -> Bool {
        let changed = isVisible ? visibleIDs.insert(id).inserted : visibleIDs.remove(id) != nil
        guard changed, !warmScheduled else { return false }
        warmScheduled = true
        return true
    }

    func consumeWarmRequest() {
        warmScheduled = false
    }

    /// Frame of a mounted card that is on screen, else nil.
    func onScreenFrame(_ id: UUID) -> CGRect? {
        guard mounted[id] != nil, let frame = frames[id] else { return nil }
        guard frame.midY > 0, frame.minY < viewport.height else { return nil }
        return frame
    }
}

/// One column step. `progress` 0 draws each card in its outgoing rect; 1 is the new layout.
struct LibraryCardFlight: Equatable {
    var outgoing: [UUID: CGRect]
    var lead: CGFloat
    /// Drives the spring. Idle tracking uses `lead` alone, with `progress` at 1 and no outgoing rect.
    var progress: CGFloat
    var focusID: UUID
}

enum LibraryFlightMath {
    /// Uniform scale. With no outgoing rect this is the live finger scale. During a flight it
    /// starts at the outgoing width times that lead and settles at 1.
    nonisolated static func scale(progress: CGFloat, lead: CGFloat, outgoingWidth: CGFloat, currentWidth: CGFloat) -> CGFloat {
        guard outgoingWidth > 1 else { return max(lead, 0.01) }
        let start = outgoingWidth / max(currentWidth, 1) * lead
        let value = start + (1 - start) * progress
        return value.isFinite && value > 0 ? value : 1
    }
}

/// Slides and scales one card from its outgoing rect to its live layout rect.
private struct LibraryCardFlightModifier: ViewModifier, Animatable {
    var progress: CGFloat
    var lead: CGFloat
    var outgoing: CGRect?
    var entering: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, lead) }
        set {
            progress = newValue.first
            lead = newValue.second
        }
    }

    func body(content: Content) -> some View {
        let progress = progress
        let lead = lead
        let outgoing = outgoing
        let entering = entering
        content.visualEffect { view, proxy in
            let current = proxy.frame(in: .scrollView)
            let usable = current.width > 1 && current.height > 1
            let scale: CGFloat
            let dx: CGFloat
            let dy: CGFloat
            let opacity: Double
            if !usable {
                scale = 1
                dx = 0
                dy = 0
                opacity = entering ? Double(progress) : 1
            } else if entering {
                scale = 1
                dx = 0
                dy = 0
                opacity = Double(progress)
            } else {
                scale = LibraryFlightMath.scale(
                    progress: progress,
                    lead: lead,
                    outgoingWidth: outgoing?.width ?? 0,
                    currentWidth: current.width
                )
                if let outgoing {
                    let cx = outgoing.midX + (current.midX - outgoing.midX) * progress
                    let cy = outgoing.midY + (current.midY - outgoing.midY) * progress
                    dx = cx - current.midX
                    dy = cy - current.midY
                } else {
                    dx = 0
                    dy = 0
                }
                opacity = 1
            }
            return view
                .scaleEffect(scale, anchor: .center)
                .offset(x: dx, y: dy)
                .opacity(opacity)
        }
    }
}

/// Keeps the thumbnail's corner radius constant in points while the card scales.
private struct LibraryFlightClipModifier: ViewModifier, Animatable {
    var progress: CGFloat
    var lead: CGFloat
    var outgoingWidth: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, lead) }
        set {
            progress = newValue.first
            lead = newValue.second
        }
    }

    func body(content: Content) -> some View {
        let progress = progress
        let lead = lead
        let outgoingWidth = outgoingWidth
        content.mask {
            GeometryReader { proxy in
                let width = proxy.size.width
                let scale = width > 1
                    ? LibraryFlightMath.scale(
                        progress: progress,
                        lead: lead,
                        outgoingWidth: outgoingWidth,
                        currentWidth: width
                    )
                    : 1
                RoundedRectangle(cornerRadius: DesignTokens.Radius.sm / max(scale, 0.01), style: .continuous)
            }
        }
    }
}

extension View {
    /// `entering` fades a card that was off screen. Otherwise the card flies from `outgoing`.
    func libraryCardFlight(outgoing: CGRect?, progress: CGFloat, lead: CGFloat, entering: Bool) -> some View {
        modifier(LibraryCardFlightModifier(progress: progress, lead: lead, outgoing: outgoing, entering: entering))
    }

    func libraryFlightClip(progress: CGFloat, lead: CGFloat, outgoingWidth: CGFloat) -> some View {
        modifier(LibraryFlightClipModifier(progress: progress, lead: lead, outgoingWidth: outgoingWidth))
    }
}
