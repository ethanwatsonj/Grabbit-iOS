//
//  ScreenshotAnnotationView.swift
//  Grabbit
//

import SwiftUI
import UIKit

struct ScreenshotAnnotationView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let entryID: UUID

    @State private var image: UIImage?
    @State private var marks: [Markup] = []
    @State private var tool: AnnotationTool = .spotlight
    @State private var selectedID: UUID?
    @State private var liveRect: CGRect?
    @State private var moveOrigin: CGRect?
    @State private var scaleOrigin: CGRect?
    @State private var emoji = "😀"
    @State private var stickerURL = ""
    @State private var loadedStickers: [String: UIImage] = [:]
    @State private var showSlackmojiPicker = false
    @State private var composingText = false
    @State private var editingTextID: UUID?
    @State private var textDraft = ""
    @State private var textColor: UInt32 = 0xFFFFFF
    @State private var textFont: TextFontStyle = .classic
    @State private var textAlign: TextAlignmentStyle = .center
    @State private var textFill: TextBackgroundStyle = .none
    @State private var textAnchor = CGPoint(x: 0.5, y: 0.42)
    @State private var textStageSize: CGSize = .zero
    @State private var undoStack: [AnnotationSnapshot] = []
    @State private var showIdentityDrawer = false
    @State private var viewportScale: CGFloat = 1
    @State private var viewportOffset: CGSize = .zero

    private let emojis = ["😀", "👍", "❤️", "🔥", "✅", "👀", "⭐️", "💡"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if composingText {
                    TextComposer(
                        text: $textDraft,
                        color: $textColor,
                        fontStyle: $textFont,
                        alignment: $textAlign,
                        backgroundStyle: $textFill,
                        anchor: $textAnchor,
                        imageSize: image?.size,
                        fillsBounds: false
                    ) {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                        }
                    }
                    .onPreferenceChange(TextStageSizeKey.self) { textStageSize = $0 }
                } else {
                    ZStack(alignment: .bottom) {
                        canvas
                        if !showIdentityDrawer {
                            VStack(spacing: 8) {
                                if tool == .emoji {
                                    emojiStrip
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                }
                                annotationTools
                            }
                            .padding(.horizontal, DesignTokens.Spacing.lg)
                            .padding(.bottom, DesignTokens.Spacing.lg)
                        }
                    }
                }
            }
            .background(DesignTokens.Color.background)
            .navigationTitle(composingText ? "Text" : "")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbarRole(.editor)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if composingText {
                        Button("Cancel") { cancelText() }
                    } else {
                        Button(action: saveAndClose) {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("Close")
                    }
                }
                if !composingText {
                    ToolbarItem(placement: .principal) {
                        AnnotationIdentityTitle(entryID: entryID) {
                            showIdentityDrawer = true
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if composingText {
                        Button("Done") { commitComposer() }
                            .fontWeight(.semibold)
                    } else {
                        Button(action: undo) {
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .accessibilityLabel("Undo")
                        .disabled(undoStack.isEmpty)
                    }
                }
            }
            .captureIdentityDrawer(isPresented: $showIdentityDrawer, entryID: entryID)
            .onChange(of: composingText) { _, composing in
                if composing { showIdentityDrawer = false }
            }
            .onChange(of: marks.map(\.stickerURL)) { _, _ in
                refreshStickerImages()
            }
            .onChange(of: tool) { _, tool in
                if tool == .emoji { SlackmojiCatalog.shared.loadIfNeeded() }
            }
            .sheet(isPresented: $showSlackmojiPicker) {
                SlackmojiPicker(selectedURL: stickerURL) { item in
                    emoji = item.name
                    stickerURL = item.imageURL.absoluteString
                    showSlackmojiPicker = false
                    refreshStickerImages(including: item.imageURL)
                }
            }
            .onAppear(perform: load)
        }
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let frame = imageFrame(in: proxy.size)
            ZStack {
                ZStack {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    Canvas { context, _ in
                        for mark in marks {
                            draw(mark, in: frame, context: &context, selected: mark.id == selectedID)
                        }
                        if let liveRect {
                            let rect = denormalize(liveRect, in: frame)
                            context.stroke(Path(rect), with: .color(.white), lineWidth: 1.5)
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .scaleEffect(viewportScale, anchor: .center)
                .offset(viewportOffset)

                AnnotationViewportGesture(
                    scale: $viewportScale,
                    offset: $viewportOffset,
                    canvasSize: proxy.size,
                    imageFrame: frame,
                    stickerScaleTarget: stickerScaleTarget(at:),
                    onStickerScale: handleStickerScale,
                    onDragChanged: { start, current in
                        handleDragChanged(start: start, current: current, frame: frame, canvasSize: proxy.size)
                    },
                    onDragEnded: { start, end in
                        handleDragEnded(start: start, end: end, frame: frame, canvasSize: proxy.size)
                    },
                    onDragCancelled: cancelDrag
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .clipped()
        }
    }

    private var emojiStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(emojis, id: \.self) { item in
                    Button(item) {
                        emoji = item
                        stickerURL = ""
                    }
                    .font(.title2)
                    .padding(6)
                    .background(
                        stickerURL.isEmpty && item == emoji ? DesignTokens.Color.primary.opacity(0.35) : Color.clear,
                        in: Circle()
                    )
                }
                if let selected = URL(string: stickerURL), !stickerURL.isEmpty {
                    SlackmojiThumbnail(url: selected)
                        .frame(width: 28, height: 28)
                        .padding(6)
                        .background(DesignTokens.Color.primary.opacity(0.35), in: Circle())
                        .accessibilityLabel(emoji)
                }
                Button {
                    showSlackmojiPicker = true
                } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.body.weight(.semibold))
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Slackmojis")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .background(DesignTokens.Color.surface)
        .onAppear { SlackmojiCatalog.shared.loadIfNeeded() }
    }

    private var annotationTools: some View {
        GrabbitToolRail(
            items: AnnotationTool.screenshotTools.map { GrabbitToolItem($0) },
            selectedID: tool.rawValue
        ) { id in
            guard let item = AnnotationTool(rawValue: id) else { return }
            if item == .text {
                beginNewText()
            } else {
                tool = item
            }
        }
    }

    private var selectedMark: Markup? {
        marks.first { $0.id == selectedID }
    }

    private func load() {
        guard let entry = library.entry(id: entryID) else { return }
        image = UIImage(contentsOfFile: entry.fileURL.path)
    }

    private func saveAndClose() {
        let snapshot = marks
        let base = image
        Task {
            let urls = snapshot.compactMap { mark -> URL? in
                guard !mark.stickerURL.isEmpty else { return nil }
                return URL(string: mark.stickerURL)
            }
            await SlackmojiImageCache.shared.prefetch(urls)
            var images = loadedStickers
            for url in urls {
                if images[url.absoluteString] == nil {
                    images[url.absoluteString] = SlackmojiImageCache.shared.cached(url)
                }
            }
            if let base {
                let flattened = MarkupRenderer.flatten(image: base, marks: snapshot, stickerImages: images)
                _ = library.replaceScreenshot(id: entryID, with: flattened)
            }
            dismiss()
        }
    }

    private func refreshStickerImages(including extra: URL? = nil) {
        var urls: [URL] = marks.compactMap { mark in
            guard !mark.stickerURL.isEmpty else { return nil }
            return URL(string: mark.stickerURL)
        }
        if let extra, !urls.contains(extra) {
            urls.append(extra)
        }
        if !stickerURL.isEmpty, let selected = URL(string: stickerURL), !urls.contains(selected) {
            urls.append(selected)
        }
        for url in urls {
            let key = url.absoluteString
            if loadedStickers[key] != nil { continue }
            if let cached = SlackmojiImageCache.shared.cached(url) {
                loadedStickers[key] = cached
                continue
            }
            Task {
                guard let image = await SlackmojiImageCache.shared.image(for: url) else { return }
                loadedStickers[key] = image
            }
        }
    }

    private func handleDragChanged(start: CGPoint, current: CGPoint, frame: CGRect, canvasSize: CGSize) {
        guard frame.width > 1, frame.height > 1 else { return }
        let start = normalize(contentPoint(start, in: canvasSize), in: frame)
        let current = normalize(contentPoint(current, in: canvasSize), in: frame)
        switch tool {
        case .spotlight, .crop:
            liveRect = rect(from: start, to: current)
        case .select:
            if moveOrigin == nil, let selected = selectedMark, selected.contains(start) {
                pushUndo()
                moveOrigin = selected.rect
            }
            if let origin = moveOrigin, let selectedID, let index = marks.firstIndex(where: { $0.id == selectedID }) {
                let dx = current.x - start.x
                let dy = current.y - start.y
                marks[index].rect = origin.offsetBy(dx: dx, dy: dy)
            }
        default:
            break
        }
    }

    private func handleDragEnded(start: CGPoint, end: CGPoint, frame: CGRect, canvasSize: CGSize) {
        defer {
            liveRect = nil
            moveOrigin = nil
        }
        guard frame.width > 1 else { return }
        let start = normalize(contentPoint(start, in: canvasSize), in: frame)
        let end = normalize(contentPoint(end, in: canvasSize), in: frame)
        let distance = hypot(end.x - start.x, end.y - start.y)
        switch tool {
        case .spotlight:
            if let liveRect, liveRect.width > 0.02, liveRect.height > 0.02 {
                pushUndo()
                let mark = Markup(kind: .spotlight, rect: liveRect, blur: false)
                marks.append(mark)
                selectedID = mark.id
            }
        case .crop:
            if let liveRect, liveRect.width > 0.05, liveRect.height > 0.05, let image {
                pushUndo()
                self.image = MarkupRenderer.cropped(image, to: liveRect)
                marks.removeAll()
                selectedID = nil
                viewportScale = 1
                viewportOffset = .zero
            }
        case .emoji:
            if distance < 0.04 {
                pushUndo()
                let side: CGFloat = 0.14
                let rect = CGRect(x: end.x - side / 2, y: end.y - side / 2, width: side, height: side)
                let mark = Markup(kind: .emoji, rect: rect, text: emoji, stickerURL: stickerURL)
                marks.append(mark)
                selectedID = mark.id
            }
        case .select:
            if distance < 0.02 {
                let hit = marks.reversed().first { $0.contains(end) }
                if let hit, hit.kind == .text, hit.id == selectedID {
                    beginEditing(hit)
                } else {
                    selectedID = hit?.id
                }
            }
            dropNoOpUndo()
        default:
            break
        }
    }

    /// Selected sticker, or the sticker under the pinch. Nil keeps canvas zoom.
    private func stickerScaleTarget(at point: CGPoint) -> UUID? {
        guard tool == .select else { return nil }
        if let selected = selectedMark, selected.kind == .emoji {
            return selected.id
        }
        return marks.reversed().first { $0.kind == .emoji && $0.contains(point) }?.id
    }

    private func handleStickerScale(id: UUID, factor: CGFloat, state: UIGestureRecognizer.State) {
        switch state {
        case .began:
            guard let index = marks.firstIndex(where: { $0.id == id }), marks[index].kind == .emoji else { return }
            pushUndo()
            scaleOrigin = marks[index].rect
            selectedID = id
        case .changed:
            guard let origin = scaleOrigin, let index = marks.firstIndex(where: { $0.id == id }) else { return }
            marks[index].rect = scaledSticker(origin, by: factor)
        case .cancelled, .failed:
            if let origin = scaleOrigin, let index = marks.firstIndex(where: { $0.id == id }) {
                marks[index].rect = origin
            }
            scaleOrigin = nil
            dropNoOpUndo()
        case .ended:
            scaleOrigin = nil
            dropNoOpUndo()
        default:
            break
        }
    }

    private func scaledSticker(_ origin: CGRect, by factor: CGFloat) -> CGRect {
        guard origin.width > 0, origin.height > 0, factor > 0 else { return origin }
        let minSide: CGFloat = 0.04
        let maxSide: CGFloat = 0.9
        let widthLimit = min(max(factor, minSide / origin.width), maxSide / origin.width)
        let heightLimit = min(max(factor, minSide / origin.height), maxSide / origin.height)
        let applied = min(widthLimit, heightLimit)
        let width = origin.width * applied
        let height = origin.height * applied
        return CGRect(
            x: origin.midX - width / 2,
            y: origin.midY - height / 2,
            width: width,
            height: height
        )
    }

    private func cancelDrag() {
        liveRect = nil
        guard let origin = moveOrigin else { return }
        if let selectedID, let index = marks.firstIndex(where: { $0.id == selectedID }) {
            marks[index].rect = origin
        }
        moveOrigin = nil
        dropNoOpUndo()
    }

    private func contentPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        guard viewportScale > 0 else { return point }
        return CGPoint(
            x: center.x + (point.x - viewportOffset.width - center.x) / viewportScale,
            y: center.y + (point.y - viewportOffset.height - center.y) / viewportScale
        )
    }

    private func beginNewText() {
        editingTextID = nil
        textDraft = ""
        textAnchor = CGPoint(x: 0.5, y: 0.42)
        composingText = true
        tool = .text
    }

    private func beginEditing(_ mark: Markup) {
        editingTextID = mark.id
        textDraft = mark.text
        textColor = mark.color
        textFont = mark.resolvedFont
        textAlign = mark.resolvedAlignment
        textFill = mark.resolvedBackground
        textAnchor = CGPoint(x: mark.rect.midX, y: mark.rect.midY)
        composingText = true
        tool = .text
    }

    private func cancelText() {
        composingText = false
        editingTextID = nil
        tool = .select
    }

    private func commitComposer() {
        let trimmed = textDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canvas = textStageSize.width > 1 ? textStageSize : (image?.size ?? CGSize(width: 390, height: 844))
        pushUndo()
        if trimmed.isEmpty {
            if let editingTextID {
                marks.removeAll { $0.id == editingTextID }
                selectedID = nil
            } else {
                dropNoOpUndo()
            }
        } else {
            let rect = TextMarkupDrawing.fittedRect(
                text: trimmed,
                color: textColor,
                font: textFont,
                alignment: textAlign,
                background: textFill,
                anchor: textAnchor,
                canvasSize: canvas
            )
            if let editingTextID, let index = marks.firstIndex(where: { $0.id == editingTextID }) {
                marks[index].text = trimmed
                marks[index].color = textColor
                marks[index].fontStyle = textFont.rawValue
                marks[index].textAlignment = textAlign.rawValue
                marks[index].textBackground = textFill.rawValue
                marks[index].rect = rect
                selectedID = editingTextID
            } else {
                var mark = Markup(kind: .text, rect: rect, text: trimmed, color: textColor)
                mark.fontStyle = textFont.rawValue
                mark.textAlignment = textAlign.rawValue
                mark.textBackground = textFill.rawValue
                marks.append(mark)
                selectedID = mark.id
            }
        }
        composingText = false
        editingTextID = nil
        tool = .select
    }

    private func pushUndo() {
        let snapshot = AnnotationSnapshot(marks: marks, selectedID: selectedID, image: image)
        guard undoStack.last != snapshot else { return }
        undoStack.append(snapshot)
        if undoStack.count > 50 {
            undoStack.removeFirst()
        }
    }

    private func dropNoOpUndo() {
        guard let last = undoStack.last, last.marks == marks, last.image === image else { return }
        undoStack.removeLast()
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        marks = previous.marks
        selectedID = previous.selectedID
        image = previous.image
    }

    private func imageFrame(in size: CGSize) -> CGRect {
        guard let image, image.size.width > 0, image.size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let scale = min(size.width / image.size.width, size.height / image.size.height)
        let width = image.size.width * scale
        let height = image.size.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    private func normalize(_ point: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(
            x: min(max((point.x - frame.minX) / frame.width, 0), 1),
            y: min(max((point.y - frame.minY) / frame.height, 0), 1)
        )
    }

    private func denormalize(_ rect: CGRect, in frame: CGRect) -> CGRect {
        CGRect(
            x: frame.minX + rect.origin.x * frame.width,
            y: frame.minY + rect.origin.y * frame.height,
            width: rect.width * frame.width,
            height: rect.height * frame.height
        )
    }

    private func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    private func draw(_ mark: Markup, in frame: CGRect, context: inout GraphicsContext, selected: Bool) {
        let rect = denormalize(mark.rect, in: frame)
        switch mark.kind {
        case .spotlight:
            var path = Path()
            path.addRect(frame)
            path.addRect(rect)
            context.fill(path, with: .color(.black.opacity(0.45)), style: FillStyle(eoFill: true))
            context.stroke(Path(rect), with: .color(.white), lineWidth: selected ? 2.5 : 1.5)
        case .text:
            if let rendered = TextMarkupDrawing.image(for: mark, displaySize: rect.size, canvasHeight: frame.height) {
                context.draw(Image(uiImage: rendered), in: rect)
            }
            if selected {
                context.stroke(Path(rect), with: .color(.white.opacity(0.9)), lineWidth: 1)
            }
        case .emoji:
            if !mark.stickerURL.isEmpty, let sticker = loadedStickers[mark.stickerURL] {
                context.draw(Image(uiImage: sticker), in: MarkupRenderer.aspectFit(sticker.size, in: rect))
            } else if mark.stickerURL.isEmpty {
                context.draw(
                    Text(mark.text).font(.system(size: min(max(rect.height * 0.82, 28), 72))),
                    in: rect
                )
            }
            if selected {
                context.stroke(Path(rect), with: .color(.white), lineWidth: 1)
            }
        default:
            break
        }
    }
}

/// Pinch zooms the canvas, or scales a sticker while Select is active. Two-finger pan moves the canvas. One-finger drags stay on the annotation tools.
private struct AnnotationViewportGesture: UIViewRepresentable {
    @Binding var scale: CGFloat
    @Binding var offset: CGSize
    var canvasSize: CGSize
    var imageFrame: CGRect
    var stickerScaleTarget: (CGPoint) -> UUID?
    var onStickerScale: (UUID, CGFloat, UIGestureRecognizer.State) -> Void
    var onDragChanged: (CGPoint, CGPoint) -> Void
    var onDragEnded: (CGPoint, CGPoint) -> Void
    var onDragCancelled: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pinch(_:)))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        let draw = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.draw(_:)))
        draw.minimumPressDuration = 0
        draw.allowableMovement = .greatestFiniteMagnitude
        draw.numberOfTouchesRequired = 1
        pinch.delegate = context.coordinator
        pan.delegate = context.coordinator
        draw.delegate = context.coordinator
        view.addGestureRecognizer(pinch)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(draw)
        context.coordinator.pinch = pinch
        context.coordinator.pan = pan
        context.coordinator.draw = draw
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.scale = $scale
        context.coordinator.offset = $offset
        context.coordinator.canvasSize = canvasSize
        context.coordinator.imageFrame = imageFrame
        context.coordinator.stickerScaleTarget = stickerScaleTarget
        context.coordinator.onStickerScale = onStickerScale
        context.coordinator.onDragChanged = onDragChanged
        context.coordinator.onDragEnded = onDragEnded
        context.coordinator.onDragCancelled = onDragCancelled
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(scale: $scale, offset: $offset)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var scale: Binding<CGFloat>
        var offset: Binding<CGSize>
        var canvasSize: CGSize = .zero
        var imageFrame: CGRect = .zero
        var stickerScaleTarget: (CGPoint) -> UUID? = { _ in nil }
        var onStickerScale: (UUID, CGFloat, UIGestureRecognizer.State) -> Void = { _, _, _ in }
        var onDragChanged: (CGPoint, CGPoint) -> Void = { _, _ in }
        var onDragEnded: (CGPoint, CGPoint) -> Void = { _, _ in }
        var onDragCancelled: () -> Void = {}
        weak var pinch: UIPinchGestureRecognizer?
        weak var pan: UIPanGestureRecognizer?
        weak var draw: UILongPressGestureRecognizer?
        private var sessionScale: CGFloat = 1
        private var sessionOffset: CGSize = .zero
        private var pinchContent: CGPoint = .zero
        private var dragStart: CGPoint = .zero
        private var scalingStickerID: UUID?

        init(scale: Binding<CGFloat>, offset: Binding<CGSize>) {
            self.scale = scale
            self.offset = offset
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            guard let pinch, let pan else { return false }
            return (gestureRecognizer === pinch && other === pan) || (gestureRecognizer === pan && other === pinch)
        }

        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                cancelDraw()
                let location = contentPoint(gesture.location(in: gesture.view), scale: scale.wrappedValue, offset: offset.wrappedValue)
                if let id = stickerScaleTarget(normalized(location)) {
                    scalingStickerID = id
                    onStickerScale(id, gesture.scale, .began)
                    return
                }
                scalingStickerID = nil
                sessionScale = scale.wrappedValue
                sessionOffset = offset.wrappedValue
                pinchContent = location
            case .changed:
                if let id = scalingStickerID {
                    onStickerScale(id, gesture.scale, .changed)
                    return
                }
                let next = min(max(sessionScale * gesture.scale, 1), 6)
                scale.wrappedValue = next
                offset.wrappedValue = clamped(offsetPlacing(pinchContent, at: gesture.location(in: gesture.view), scale: next))
            case .ended, .cancelled, .failed:
                if let id = scalingStickerID {
                    onStickerScale(id, gesture.scale, gesture.state)
                    scalingStickerID = nil
                    resyncPan(in: gesture.view)
                    return
                }
                offset.wrappedValue = clamped(offset.wrappedValue)
                resyncPan(in: gesture.view)
            default:
                break
            }
        }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            guard scalingStickerID == nil else { return }
            guard pinch?.state != .began, pinch?.state != .changed else { return }
            switch gesture.state {
            case .began:
                cancelDraw()
                sessionScale = scale.wrappedValue
                sessionOffset = offset.wrappedValue
            case .changed:
                let translation = gesture.translation(in: gesture.view)
                offset.wrappedValue = clamped(CGSize(
                    width: sessionOffset.width + translation.x,
                    height: sessionOffset.height + translation.y
                ))
            case .ended, .cancelled, .failed:
                offset.wrappedValue = clamped(offset.wrappedValue)
            default:
                break
            }
        }

        @objc func draw(_ gesture: UILongPressGestureRecognizer) {
            let location = gesture.location(in: gesture.view)
            switch gesture.state {
            case .began:
                dragStart = location
                onDragChanged(dragStart, location)
            case .changed:
                onDragChanged(dragStart, location)
            case .ended:
                onDragEnded(dragStart, location)
            case .cancelled, .failed:
                onDragCancelled()
            default:
                break
            }
        }

        private func cancelDraw() {
            guard let draw, draw.state == .began || draw.state == .changed else { return }
            draw.isEnabled = false
            draw.isEnabled = true
            onDragCancelled()
        }

        private func resyncPan(in view: UIView?) {
            guard pan?.state == .began || pan?.state == .changed else { return }
            pan?.setTranslation(.zero, in: view)
            sessionOffset = offset.wrappedValue
            sessionScale = scale.wrappedValue
        }

        private func normalized(_ point: CGPoint) -> CGPoint {
            let frame = imageFrame
            guard frame.width > 1, frame.height > 1 else { return point }
            return CGPoint(
                x: (point.x - frame.minX) / frame.width,
                y: (point.y - frame.minY) / frame.height
            )
        }

        private func contentPoint(_ point: CGPoint, scale: CGFloat, offset: CGSize) -> CGPoint {
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            guard scale > 0 else { return point }
            return CGPoint(
                x: center.x + (point.x - offset.width - center.x) / scale,
                y: center.y + (point.y - offset.height - center.y) / scale
            )
        }

        private func offsetPlacing(_ content: CGPoint, at point: CGPoint, scale: CGFloat) -> CGSize {
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            return CGSize(
                width: point.x - center.x - (content.x - center.x) * scale,
                height: point.y - center.y - (content.y - center.y) * scale
            )
        }

        private func clamped(_ proposed: CGSize) -> CGSize {
            let view = canvasSize
            let frame = imageFrame
            let current = scale.wrappedValue
            guard view.width > 1, view.height > 1, frame.width > 1, frame.height > 1 else { return .zero }
            let center = CGPoint(x: view.width / 2, y: view.height / 2)
            func axis(minEdge: CGFloat, length: CGFloat, viewLength: CGFloat, mid: CGFloat, proposed: CGFloat) -> CGFloat {
                let scaled = length * current
                let base = mid + (minEdge - mid) * current
                if scaled <= viewLength + 0.5 {
                    return (viewLength - scaled) / 2 - base
                }
                let lower = viewLength - scaled - base
                let upper = -base
                return min(max(proposed, lower), upper)
            }
            return CGSize(
                width: axis(minEdge: frame.minX, length: frame.width, viewLength: view.width, mid: center.x, proposed: proposed.width),
                height: axis(minEdge: frame.minY, length: frame.height, viewLength: view.height, mid: center.y, proposed: proposed.height)
            )
        }
    }
}
