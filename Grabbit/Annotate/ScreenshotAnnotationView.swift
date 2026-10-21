//
//  ScreenshotAnnotationView.swift
//  Grabbit
//

import SwiftUI
import UIKit

private struct DraggedAsset {
    var tool: AnnotationTool
    var location: CGPoint
}

private struct SelectPressState {
    var hitID: UUID?
    var canDelete: Bool
    var moved = false
    var toasted = false
}

struct ScreenshotAnnotationView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.identityDrawerOverlap) private var identityDrawerOverlap
    let entryID: UUID

    @State private var image: UIImage?
    @State private var originalImage: UIImage?
    @State private var marks: [Markup] = []
    @State private var tool: AnnotationTool = .select
    @State private var selectedID: UUID?
    @State private var liveRect: CGRect?
    /// Normalized crop rect while the crop tool is active (starts as the full image); applied when leaving the tool.
    @State private var pendingCrop: CGRect?
    @State private var moveOrigin: CGRect?
    @State private var resizeHandle: SpotlightHandle?
    @State private var scaleOrigin: CGRect?
    @State private var rotationOrigin: CGFloat = 0
    @State private var rotationSnapped = false
    @State private var emoji = "😀"
    @State private var stickerURL = ""
    @State private var loadedStickers: [String: UIImage] = [:]
    @State private var showSlackmojiPicker = false
    @State private var composingText = false
    @State private var editingTextID: UUID?
    @State private var textDraft = ""
    @State private var textColor: UInt32 = 0xFFFFFF
    @State private var textFont: TextFontStyle = .sans
    @State private var textAlign: TextAlignmentStyle = .center
    @State private var textFill: TextBackgroundStyle = .none
    @State private var textAnchor = CGPoint(x: 0.5, y: 0.5)
    @State private var textStageSize: CGSize = .zero
    @State private var undoStack: [AnnotationSnapshot] = []
    @State private var redoStack: [AnnotationSnapshot] = []
    @State private var showIdentityDrawer = false
    @State private var viewportScale: CGFloat = 1
    @State private var viewportOffset: CGSize = .zero
    @State private var showSpotlightSettings = false
    @State private var spotlightDim: CGFloat = SpotlightMetrics.dimDefault
    @State private var spotlightBlur: CGFloat = SpotlightMetrics.blurDefault
    @State private var spotlightSettingsBaseline: AnnotationSnapshot?
    @State private var spotlightBlurCache = SpotlightBlurCache()
    @State private var spotlightButtonFrame: CGRect = .zero
    @State private var toolFrames: [String: CGRect] = [:]
    @State private var stageSize: CGSize = .zero
    @State private var draggedAsset: DraggedAsset?
    @State private var editingStickerID: UUID?
    @State private var sharePayload: SharePayload?
    @State private var sharing = false
    /// Mark shown under the proximity delete toast after a press-and-hold.
    @State private var deleteToastMarkID: UUID?
    @State private var selectPress: SelectPressState?
    @State private var deleteHoldTask: Task<Void, Never>?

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
                    ZStack {
                        VStack(spacing: 0) {
                            canvas
                            if !showIdentityDrawer {
                                VStack(spacing: 8) {
                                    if showSpotlightSettings {
                                        SpotlightSettingsPanel(
                                            dimOpacity: Binding(
                                                get: { spotlightDim },
                                                set: { spotlightDim = $0; applySpotlightMetrics() }
                                            ),
                                            blurRadius: Binding(
                                                get: { spotlightBlur },
                                                set: { spotlightBlur = $0; applySpotlightMetrics() }
                                            ),
                                            affectsAll: marks.filter { $0.kind == .spotlight }.count > 1
                                        )
                                        .padding(.leading, spotlightPanelLeading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, DesignTokens.Spacing.lg)
                                    }
                                    annotationTools
                                }
                            }
                        }
                        if let draggedAsset {
                            draggedAssetGhost(draggedAsset)
                                .position(draggedAsset.location)
                                .allowsHitTesting(false)
                        }
                    }
                    .coordinateSpace(name: "annotationStage")
                    .onPreferenceChange(GrabbitToolFrameKey.self) { frames in
                        toolFrames = frames
                        spotlightButtonFrame = frames[AnnotationTool.spotlight.rawValue] ?? .zero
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
                ToolbarItemGroup(placement: .confirmationAction) {
                    if composingText {
                        Button("Done") { commitComposer() }
                            .fontWeight(.semibold)
                    } else {
                        HStack(spacing: 8) {
                            Button(action: undo) {
                                Image(systemName: "arrow.uturn.backward")
                            }
                            .accessibilityLabel("Undo")
                            .disabled(undoStack.isEmpty && !hasPendingCropAdjustment)
                            Button(action: redo) {
                                Image(systemName: "arrow.uturn.forward")
                            }
                            .accessibilityLabel("Redo")
                            .disabled(redoStack.isEmpty)
                            Menu {
                                Button {
                                    Task { await shareAnnotated() }
                                } label: {
                                    Label(sharing ? "Sharing" : "Share", systemImage: "square.and.arrow.up")
                                }
                                .disabled(sharing || image == nil)
                                Button(action: revertToOriginal) {
                                    Label("Revert to Original", systemImage: "arrow.counterclockwise")
                                }
                                .disabled(!canRevert)
                            } label: {
                                Image(systemName: "ellipsis")
                            }
                            .accessibilityLabel("More")
                        }
                    }
                }
            }
            .sheet(item: $sharePayload) { payload in
                ActivityShareSheet(items: payload.items) {
                    sharePayload = nil
                }
            }
            .captureIdentityDrawer(isPresented: $showIdentityDrawer, entryID: entryID)
            .onChange(of: composingText) { _, composing in
                if composing {
                    showIdentityDrawer = false
                    dismissDeleteToast()
                }
            }
            .onChange(of: marks.map(\.stickerURL)) { _, _ in
                refreshStickerImages()
            }
            .onChange(of: tool) { previous, tool in
                if previous == .crop, tool != .crop {
                    commitPendingCropIfNeeded()
                    restoreCropViewport()
                }
                if tool == .crop, previous != .crop {
                    beginCropSession()
                }
            }
            .onChange(of: showSlackmojiPicker) { _, showing in
                if !showing { editingStickerID = nil }
            }
            .sheet(isPresented: $showSlackmojiPicker) {
                SlackmojiPicker(selectedURL: stickerURL) { item in
                    if let editingStickerID, let index = marks.firstIndex(where: { $0.id == editingStickerID }) {
                        pushUndo()
                        marks[index].text = item.name
                        marks[index].stickerURL = item.imageURL.absoluteString
                    } else {
                        emoji = item.name
                        stickerURL = item.imageURL.absoluteString
                        insertStickerAtCenter()
                    }
                    showSlackmojiPicker = false
                    refreshStickerImages(including: item.imageURL)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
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
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                    }
                    Canvas { context, _ in
                        drawSpotlightSuppression(in: frame, context: &context)
                        // Keep text/stickers inside the image — including rotated sticker corners.
                        context.drawLayer { layer in
                            layer.clip(to: Path(frame))
                            for mark in marks where mark.kind != .spotlight {
                                draw(mark, in: frame, context: &layer, selected: mark.id == selectedID)
                            }
                        }
                        if tool == .crop {
                            drawCropPreview(in: frame, context: &context)
                        } else if let liveRect {
                            let rect = denormalize(liveRect, in: frame)
                            context.stroke(Path(rect), with: .color(.white), lineWidth: 1.5)
                        } else if tool == .select, let selected = selectedMark, selected.kind == .spotlight {
                            drawSpotlightHandles(around: denormalize(selected.rect, in: frame), context: &context)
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
                    stickerTransformTarget: stickerTransformTarget(at:),
                    onStickerTransform: handleStickerTransform,
                    onDragChanged: { start, current in
                        handleDragChanged(start: start, current: current, frame: frame, canvasSize: proxy.size)
                    },
                    onDragEnded: { start, end in
                        handleDragEnded(start: start, end: end, frame: frame, canvasSize: proxy.size)
                    },
                    onDragCancelled: cancelDrag
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                .allowsHitTesting(deleteToastMarkID == nil)

                if let toastMark = deleteToastMark {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { dismissDeleteToast() }
                    AnnotationDeleteToast(action: deleteSelectedMark)
                        .position(deleteToastPosition(for: toastMark, frame: frame, canvasSize: proxy.size))
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: deleteToastMarkID)
            .offset(y: -drawerLift(in: proxy.size))
            .animation(.spring(response: 0.34, dampingFraction: 0.9), value: identityDrawerOverlap)
            .clipped()
            .onAppear { stageSize = proxy.size }
            .onChange(of: proxy.size) { _, size in stageSize = size }
        }
    }

    private func ensureStickerSelection() {
        guard stickerURL.isEmpty, let first = SlackmojiCatalog.shared.entries.first else { return }
        emoji = first.name
        stickerURL = first.imageURL.absoluteString
    }

    private var insertToolIDs: Set<String> {
        [AnnotationTool.spotlight.rawValue, AnnotationTool.emoji.rawValue, AnnotationTool.text.rawValue]
    }

    private var annotationTools: some View {
        GrabbitToolRail(
            items: AnnotationTool.screenshotTools.map { GrabbitToolItem($0) },
            selectedID: tool == .crop ? AnnotationTool.crop.rawValue : nil,
            onSelect: { id in
                guard let item = AnnotationTool(rawValue: id) else { return }
                dismissSpotlightSettings()
                switch item {
                case .crop:
                    tool = tool == .crop ? .select : .crop
                case .text:
                    beginNewText()
                case .emoji:
                    beginStickerInsert()
                case .spotlight:
                    insertSpotlightAtCenter()
                default:
                    break
                }
            },
            dragIDs: insertToolIDs,
            onDrag: { id, phase, location in
                guard let item = AnnotationTool(rawValue: id) else { return }
                if phase == .changed, item == .emoji {
                    SlackmojiCatalog.shared.loadIfNeeded()
                    ensureStickerSelection()
                }
                switch phase {
                case .changed:
                    draggedAsset = DraggedAsset(tool: item, location: location)
                case .ended:
                    dropDraggedAsset(item, at: location)
                }
            },
            chrome: .bottomBar
        )
    }

    @ViewBuilder
    private func draggedAssetGhost(_ asset: DraggedAsset) -> some View {
        let frame = imageFrame(in: stageSize)
        switch asset.tool {
        case .text:
            Text("Text")
                .font(.system(size: TextMarkupDrawing.fontSize(canvasHeight: max(frame.height, 1)), weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
        case .emoji:
            let side = max(36, min(frame.width, frame.height) * 0.12)
            if let url = URL(string: stickerURL), !stickerURL.isEmpty {
                SlackmojiThumbnail(url: url)
                    .frame(width: side, height: side)
            } else {
                Text(emoji.isEmpty ? "😀" : emoji)
                    .font(.system(size: side))
            }
        case .spotlight:
            let side = max(72, min(frame.width, frame.height) * 0.28)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(.white, lineWidth: 2)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .frame(width: side, height: side)
        default:
            EmptyView()
        }
    }

    private func leaveCropIfNeeded() {
        guard tool == .crop else { return }
        commitPendingCropIfNeeded()
        tool = .select
    }

    private func dropDraggedAsset(_ kind: AnnotationTool, at stagePoint: CGPoint) {
        draggedAsset = nil
        guard !railContains(stagePoint) else { return }
        guard stageSize.width > 1, stageSize.height > 1 else { return }
        let currentFrame = imageFrame(in: stageSize)
        let content = contentPoint(stagePoint, in: stageSize)
        guard currentFrame.contains(content) else { return }
        leaveCropIfNeeded()
        let frame = imageFrame(in: stageSize)
        guard frame.width > 1, frame.height > 1 else { return }
        let point = normalize(content, in: frame)
        pushUndo()
        switch kind {
        case .text:
            let rect = TextMarkupDrawing.fittedRect(
                text: "Text",
                color: textColor,
                font: textFont,
                alignment: textAlign,
                background: textFill,
                anchor: point,
                canvasSize: frame.size
            )
            var mark = Markup(kind: .text, rect: rect, text: "Text", color: textColor)
            mark.fontStyle = textFont.rawValue
            mark.textAlignment = textAlign.rawValue
            mark.textBackground = textFill.rawValue
            marks.append(mark)
            selectedID = mark.id
        case .emoji:
            ensureStickerSelection()
            let mark = Markup(
                kind: .emoji,
                rect: placedStickerRect(at: point),
                text: emoji.isEmpty ? "sticker" : emoji,
                stickerURL: stickerURL
            )
            marks.append(mark)
            selectedID = mark.id
            if let url = URL(string: stickerURL), !stickerURL.isEmpty {
                refreshStickerImages(including: url)
            }
        case .spotlight:
            let mark = Markup(
                kind: .spotlight,
                rect: placedSpotlightRect(at: point, frame: frame),
                dimOpacity: spotlightDim,
                blurRadius: spotlightBlur
            )
            marks.append(mark)
            selectedID = mark.id
        default:
            dropNoOpUndo()
        }
        tool = .select
    }

    private func beginStickerInsert() {
        leaveCropIfNeeded()
        editingStickerID = nil
        SlackmojiCatalog.shared.loadIfNeeded()
        ensureStickerSelection()
        showSlackmojiPicker = true
    }

    private func insertStickerAtCenter() {
        leaveCropIfNeeded()
        guard stageSize.width > 1, stageSize.height > 1 else { return }
        let frame = imageFrame(in: stageSize)
        guard frame.width > 1, frame.height > 1 else { return }
        ensureStickerSelection()
        pushUndo()
        let mark = Markup(
            kind: .emoji,
            rect: placedStickerRect(at: CGPoint(x: 0.5, y: 0.5)),
            text: emoji.isEmpty ? "sticker" : emoji,
            stickerURL: stickerURL
        )
        marks.append(mark)
        selectedID = mark.id
        tool = .select
        if let url = URL(string: stickerURL), !stickerURL.isEmpty {
            refreshStickerImages(including: url)
        }
    }

    private func insertSpotlightAtCenter() {
        leaveCropIfNeeded()
        guard stageSize.width > 1, stageSize.height > 1 else { return }
        let frame = imageFrame(in: stageSize)
        guard frame.width > 1, frame.height > 1 else { return }
        pushUndo()
        let mark = Markup(
            kind: .spotlight,
            rect: placedSpotlightRect(at: CGPoint(x: 0.5, y: 0.5), frame: frame),
            dimOpacity: spotlightDim,
            blurRadius: spotlightBlur
        )
        marks.append(mark)
        selectedID = mark.id
        tool = .select
    }

    private func placedStickerRect(at point: CGPoint) -> CGRect {
        let side: CGFloat = 0.14
        return CGRect(
            x: point.x - side / 2,
            y: point.y - side / 2,
            width: side,
            height: side
        ).clampedToUnitImage()
    }

    private func placedSpotlightRect(at point: CGPoint, frame: CGRect) -> CGRect {
        let shorter = min(frame.width, frame.height)
        let side = shorter * 0.28
        let width = min(0.9, side / frame.width)
        let height = min(0.9, side / frame.height)
        return CGRect(
            x: point.x - width / 2,
            y: point.y - height / 2,
            width: width,
            height: height
        ).clampedToUnitImage()
    }

    private func railContains(_ point: CGPoint) -> Bool {
        toolFrames.values.contains { $0.insetBy(dx: -20, dy: -20).contains(point) }
    }

    private func openSelectedMark(_ mark: Markup) {
        switch mark.kind {
        case .text:
            beginEditing(mark)
        case .emoji:
            editingStickerID = mark.id
            stickerURL = mark.stickerURL
            emoji = mark.text.isEmpty ? "😀" : mark.text
            showSlackmojiPicker = true
        case .spotlight:
            if showSpotlightSettings {
                dismissSpotlightSettings()
            } else {
                presentSpotlightSettings()
            }
        default:
            break
        }
    }

    private var spotlightPanelLeading: CGFloat {
        let raw = spotlightButtonFrame.midX - DesignTokens.Spacing.lg - 120
        return max(8 - DesignTokens.Spacing.lg, raw)
    }

    private var selectedMark: Markup? {
        marks.first { $0.id == selectedID }
    }

    private var deleteToastMark: Markup? {
        guard let deleteToastMarkID else { return nil }
        return marks.first { $0.id == deleteToastMarkID }
    }

    private var canRevert: Bool {
        !marks.isEmpty || image !== originalImage || hasPendingCropAdjustment
    }

    /// True when crop mode has a rect smaller than the full image.
    private var hasPendingCropAdjustment: Bool {
        guard tool == .crop, let pendingCrop else { return false }
        return Self.isMeaningfulCrop(pendingCrop)
    }

    private static func isDeletableKind(_ kind: AnnotationTool) -> Bool {
        kind == .text || kind == .emoji || kind == .spotlight
    }

    private func deleteSelectedMark() {
        let id = deleteToastMarkID ?? selectedID
        guard let id, let mark = marks.first(where: { $0.id == id }), Self.isDeletableKind(mark.kind) else { return }
        pushUndo()
        marks.removeAll { $0.id == id }
        selectedID = nil
        editingStickerID = nil
        dismissDeleteToast()
        if showSpotlightSettings {
            dismissSpotlightSettings()
        }
    }

    private func dismissDeleteToast() {
        deleteHoldTask?.cancel()
        deleteHoldTask = nil
        deleteToastMarkID = nil
    }

    private func deleteToastPosition(for mark: Markup, frame: CGRect, canvasSize: CGSize) -> CGPoint {
        let rect = denormalize(mark.rect, in: frame)
        let content = CGPoint(x: rect.midX, y: max(rect.minY - 28, frame.minY + 8))
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        return CGPoint(
            x: center.x + (content.x - center.x) * viewportScale + viewportOffset.width,
            y: center.y + (content.y - center.y) * viewportScale + viewportOffset.height
        )
    }

    private func load() {
        guard let entry = library.entry(id: entryID) else { return }
        PerFieldSuggestionStore.shared.prepare(entryID: entryID, library: library)
        image = UIImage(contentsOfFile: entry.fileURL.path)
        if let originalURL = entry.originalURL {
            originalImage = UIImage(contentsOfFile: originalURL.path) ?? image
        } else {
            originalImage = image
        }
    }

    private func revertToOriginal() {
        guard let originalImage, canRevert else { return }
        pushUndo()
        image = originalImage
        marks.removeAll()
        selectedID = nil
        pendingCrop = nil
        liveRect = nil
        moveOrigin = nil
        resizeHandle = nil
        if tool == .crop {
            tool = .select
        } else {
            restoreCropViewport()
        }
    }

    private func saveAndClose() {
        leaveCropIfNeeded()
        let snapshot = marks
        let base = image
        Task {
            if let flattened = await flattenedImage(base: base, marks: snapshot) {
                _ = library.replaceScreenshot(id: entryID, with: flattened)
            }
            dismiss()
        }
    }

    private func shareAnnotated() async {
        guard !sharing else { return }
        leaveCropIfNeeded()
        sharing = true
        defer { sharing = false }
        guard let flattened = await flattenedImage(base: image, marks: marks),
              let data = flattened.pngData() else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Grabbit-\(entryID.uuidString)")
            .appendingPathExtension("png")
        do {
            try data.write(to: url, options: .atomic)
            sharePayload = SharePayload(items: [url])
        } catch {
            return
        }
    }

    private func flattenedImage(base: UIImage?, marks snapshot: [Markup]) async -> UIImage? {
        guard let base else { return nil }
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
        return MarkupRenderer.flatten(image: base, marks: snapshot, stickerImages: images)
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
        let viewDistance = hypot(current.x - start.x, current.y - start.y)
        if showSpotlightSettings, viewDistance > 12 {
            dismissSpotlightSettings()
        }
        guard frame.width > 1, frame.height > 1 else { return }
        let contentStart = contentPoint(start, in: canvasSize)
        let contentCurrent = contentPoint(current, in: canvasSize)
        let normStart = normalize(contentStart, in: frame)
        let normCurrent = normalize(contentCurrent, in: frame)
        switch tool {
        case .crop:
            updateCropDrag(from: normStart, to: normCurrent, contentStart: contentStart, frame: frame)
        case .select:
            if selectPress == nil {
                armSelectPress(at: normStart, contentPoint: contentStart, frame: frame)
            }
            if moveOrigin == nil {
                if beginSpotlightHandleIfNeeded(at: contentStart, frame: frame) {
                    markSelectPressMoved()
                } else if viewDistance > 12 {
                    markSelectPressMoved()
                    if !beginSpotlightBodyMoveIfNeeded(at: contentStart, frame: frame),
                       let selected = selectedMark, selected.contains(normStart) {
                        pushUndo()
                        moveOrigin = selected.rect
                    }
                }
            }
            if let origin = moveOrigin, let selectedID, let index = marks.firstIndex(where: { $0.id == selectedID }) {
                if marks[index].kind == .spotlight {
                    applySpotlightEdit(from: normStart, to: normCurrent)
                } else {
                    marks[index].rect = origin
                        .offsetBy(dx: normCurrent.x - normStart.x, dy: normCurrent.y - normStart.y)
                        .clampedToUnitImage()
                }
            }
        default:
            break
        }
    }

    private func handleDragEnded(start: CGPoint, end: CGPoint, frame: CGRect, canvasSize: CGSize) {
        let toasted = selectPress?.toasted == true
        defer {
            liveRect = nil
            moveOrigin = nil
            resizeHandle = nil
            clearSelectPress()
        }
        guard frame.width > 1 else { return }
        let contentEnd = contentPoint(end, in: canvasSize)
        let normStart = normalize(contentPoint(start, in: canvasSize), in: frame)
        let normEnd = normalize(contentEnd, in: frame)
        let distance = hypot(normEnd.x - normStart.x, normEnd.y - normStart.y)
        switch tool {
        case .crop:
            moveOrigin = nil
            resizeHandle = nil
        case .select:
            if toasted {
                dropNoOpUndo()
                return
            }
            if distance < 0.02 {
                let hit = marks.reversed().first { $0.contains(normEnd) }
                if let hit, hit.id == selectedID {
                    dismissDeleteToast()
                    openSelectedMark(hit)
                } else {
                    selectedID = hit?.id
                    if hit?.id != deleteToastMarkID {
                        dismissDeleteToast()
                    }
                }
            }
            dropNoOpUndo()
        default:
            break
        }
    }

    private func armSelectPress(at normStart: CGPoint, contentPoint: CGPoint, frame: CGRect) {
        let hit = marks.reversed().first { $0.contains(normStart) }
        let onHandle: Bool = {
            guard let hit, hit.kind == .spotlight, selectedMark?.id == hit.id else { return false }
            return spotlightHandle(at: contentPoint, rect: hit.rect, frame: frame) != nil
        }()
        let canDelete = (hit.map { Self.isDeletableKind($0.kind) } ?? false) && !onHandle
        selectPress = SelectPressState(hitID: hit?.id, canDelete: canDelete)
        deleteHoldTask?.cancel()
        guard canDelete, let id = hit?.id else { return }
        deleteHoldTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            guard let press = selectPress, !press.moved, press.hitID == id else { return }
            selectedID = id
            deleteToastMarkID = id
            selectPress?.toasted = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    private func markSelectPressMoved() {
        selectPress?.moved = true
        deleteHoldTask?.cancel()
        deleteHoldTask = nil
        if deleteToastMarkID != nil {
            dismissDeleteToast()
        }
    }

    private func clearSelectPress() {
        deleteHoldTask?.cancel()
        deleteHoldTask = nil
        selectPress = nil
    }

    /// Pinch or twist on a selected sticker scales and rotates it. Nil keeps canvas zoom.
    private func stickerTransformTarget(at point: CGPoint) -> UUID? {
        if let selected = selectedMark, selected.kind == .emoji,
           selected.rect.insetBy(dx: -0.04, dy: -0.04).contains(point) {
            return selected.id
        }
        guard tool == .select else { return nil }
        return marks.reversed().first { $0.kind == .emoji && $0.contains(point) }?.id
    }

    private func handleStickerTransform(id: UUID, factor: CGFloat, rotation: CGFloat, state: UIGestureRecognizer.State) {
        switch state {
        case .began:
            guard let index = marks.firstIndex(where: { $0.id == id }), marks[index].kind == .emoji else { return }
            pushUndo()
            scaleOrigin = marks[index].rect
            rotationOrigin = marks[index].rotation
            rotationSnapped = marks[index].rotation == 0
            selectedID = id
        case .changed:
            guard let origin = scaleOrigin, let index = marks.firstIndex(where: { $0.id == id }) else { return }
            marks[index].rect = scaledSticker(origin, by: factor)
            let angle = normalizedAngle(rotationOrigin + rotation)
            let snaps = abs(angle) < Self.uprightSnapAngle
            if snaps, !rotationSnapped {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            rotationSnapped = snaps
            marks[index].rotation = snaps ? 0 : angle
        case .cancelled, .failed:
            if let origin = scaleOrigin, let index = marks.firstIndex(where: { $0.id == id }) {
                marks[index].rect = origin
                marks[index].rotation = rotationOrigin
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

    private static let uprightSnapAngle: CGFloat = .pi / 30

    /// Wraps to (-π, π] so upright snapping works after full turns.
    private func normalizedAngle(_ angle: CGFloat) -> CGFloat {
        let wrapped = angle.truncatingRemainder(dividingBy: 2 * .pi)
        if wrapped > .pi { return wrapped - 2 * .pi }
        if wrapped <= -.pi { return wrapped + 2 * .pi }
        return wrapped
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
        ).clampedToUnitImage()
    }

    private func cancelDrag() {
        liveRect = nil
        clearSelectPress()
        if tool == .crop {
            if let origin = moveOrigin {
                pendingCrop = origin
            }
            moveOrigin = nil
            resizeHandle = nil
            return
        }
        guard let origin = moveOrigin else { return }
        if let selectedID, let index = marks.firstIndex(where: { $0.id == selectedID }) {
            marks[index].rect = origin
        }
        moveOrigin = nil
        resizeHandle = nil
        dropNoOpUndo()
    }

    private func beginCropSession() {
        selectedID = nil
        dismissDeleteToast()
        dismissSpotlightSettings()
        pendingCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
        liveRect = nil
        moveOrigin = nil
        resizeHandle = nil
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) {
            viewportScale = CropMetrics.viewportScale
            viewportOffset = .zero
        }
    }

    private func restoreCropViewport() {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) {
            viewportScale = 1
            viewportOffset = .zero
        }
    }

    private func updateCropDrag(from start: CGPoint, to current: CGPoint, contentStart: CGPoint, frame: CGRect) {
        let crop = pendingCrop ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        if moveOrigin == nil {
            if let handle = spotlightHandle(at: contentStart, rect: crop, frame: frame) {
                moveOrigin = crop
                resizeHandle = handle
            } else if crop.contains(start) {
                moveOrigin = crop
                resizeHandle = nil
            } else {
                return
            }
        }
        guard let origin = moveOrigin else { return }
        let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
        if let resizeHandle {
            pendingCrop = resizedCrop(origin, handle: resizeHandle, by: delta)
        } else {
            pendingCrop = origin
                .offsetBy(dx: delta.width, dy: delta.height)
                .clampedToUnitImage()
        }
    }

    private func resizedCrop(_ origin: CGRect, handle: SpotlightHandle, by delta: CGSize) -> CGRect {
        let minimum = CropMetrics.minNormalizedSize
        var minX = origin.minX
        var minY = origin.minY
        var maxX = origin.maxX
        var maxY = origin.maxY
        if handle.movesMinX {
            minX = min(max(0, origin.minX + delta.width), max(0, origin.maxX - minimum))
        }
        if handle.movesMaxX {
            maxX = max(min(1, origin.maxX + delta.width), min(1, origin.minX + minimum))
        }
        if handle.movesMinY {
            minY = min(max(0, origin.minY + delta.height), max(0, origin.maxY - minimum))
        }
        if handle.movesMaxY {
            maxY = max(min(1, origin.maxY + delta.height), min(1, origin.minY + minimum))
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Starts a resize when the finger lands on a spotlight handle.
    private func beginSpotlightHandleIfNeeded(at point: CGPoint, frame: CGRect) -> Bool {
        guard moveOrigin == nil, let selected = selectedMark, selected.kind == .spotlight else { return false }
        guard let handle = spotlightHandle(at: point, rect: selected.rect, frame: frame) else { return false }
        pushUndo()
        moveOrigin = selected.rect
        resizeHandle = handle
        return true
    }

    /// Starts moving the selected spotlight body after the drag clears the hold threshold.
    private func beginSpotlightBodyMoveIfNeeded(at point: CGPoint, frame: CGRect) -> Bool {
        guard moveOrigin == nil, let selected = selectedMark, selected.kind == .spotlight else { return false }
        guard selected.contains(normalize(point, in: frame)) else { return false }
        pushUndo()
        moveOrigin = selected.rect
        resizeHandle = nil
        return true
    }

    private func applySpotlightEdit(from start: CGPoint, to current: CGPoint) {
        guard let origin = moveOrigin, let selectedID, let index = marks.firstIndex(where: { $0.id == selectedID }) else { return }
        let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
        if let resizeHandle {
            marks[index].rect = resizedSpotlight(origin, handle: resizeHandle, by: delta)
        } else {
            marks[index].rect = origin
                .offsetBy(dx: delta.width, dy: delta.height)
                .clampedToUnitImage()
        }
    }

    private func spotlightHandle(at point: CGPoint, rect: CGRect, frame: CGRect) -> SpotlightHandle? {
        let display = denormalize(rect, in: frame)
        let radius = SpotlightHandle.hitRadius / max(viewportScale, 0.25)
        let inner = display.insetBy(
            dx: min(radius, display.width * 0.34),
            dy: min(radius, display.height * 0.34)
        )
        if inner.width > 12, inner.height > 12, inner.contains(point) {
            return nil
        }
        var best: (SpotlightHandle, CGFloat)?
        for handle in SpotlightHandle.allCases {
            let center = handle.point(on: display)
            let distance = hypot(point.x - center.x, point.y - center.y)
            guard distance <= radius else { continue }
            if best == nil || distance < best!.1 {
                best = (handle, distance)
            }
        }
        return best?.0
    }

    private func resizedSpotlight(_ origin: CGRect, handle: SpotlightHandle, by delta: CGSize) -> CGRect {
        let minimum: CGFloat = 0.035
        var minX = origin.minX
        var minY = origin.minY
        var maxX = origin.maxX
        var maxY = origin.maxY
        if handle.movesMinX {
            minX = min(max(0, origin.minX + delta.width), max(0, origin.maxX - minimum))
        }
        if handle.movesMaxX {
            maxX = max(min(1, origin.maxX + delta.width), min(1, origin.minX + minimum))
        }
        if handle.movesMinY {
            minY = min(max(0, origin.minY + delta.height), max(0, origin.maxY - minimum))
        }
        if handle.movesMaxY {
            maxY = max(min(1, origin.maxY + delta.height), min(1, origin.minY + minimum))
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func drawSpotlightHandles(around rect: CGRect, context: inout GraphicsContext) {
        let radius = SpotlightHandle.displayRadius / max(viewportScale, 0.25)
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(0.28), radius: 1.5 / max(viewportScale, 0.25), x: 0, y: 0.5 / max(viewportScale, 0.25)))
            for handle in SpotlightHandle.allCases {
                let center = handle.point(on: rect)
                let dot = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                layer.fill(Path(ellipseIn: dot), with: .color(.white))
                layer.stroke(Path(ellipseIn: dot), with: .color(.black.opacity(0.22)), lineWidth: 1 / max(viewportScale, 0.25))
            }
        }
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
        textAnchor = CGPoint(x: 0.5, y: 0.5)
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
        if !redoStack.isEmpty {
            withAnimation(.spring(duration: 0.32, bounce: 0.12)) {
                redoStack.removeAll()
            }
        }
    }

    private func dropNoOpUndo() {
        guard let last = undoStack.last, last.marks == marks, last.image === image else { return }
        undoStack.removeLast()
    }

    private func undo() {
        if tool == .crop, let pendingCrop, Self.isMeaningfulCrop(pendingCrop) {
            self.pendingCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
            liveRect = nil
            moveOrigin = nil
            resizeHandle = nil
            return
        }
        guard let previous = undoStack.popLast() else { return }
        let current = AnnotationSnapshot(marks: marks, selectedID: selectedID, image: image)
        withAnimation(.spring(duration: 0.32, bounce: 0.12)) {
            redoStack.append(current)
        }
        marks = previous.marks
        selectedID = previous.selectedID
        image = previous.image
        pendingCrop = nil
        liveRect = nil
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(AnnotationSnapshot(marks: marks, selectedID: selectedID, image: image))
        marks = next.marks
        selectedID = next.selectedID
        image = next.image
        pendingCrop = nil
        liveRect = nil
    }

    private func commitPendingCropIfNeeded() {
        let crop = pendingCrop
        pendingCrop = nil
        liveRect = nil
        moveOrigin = nil
        resizeHandle = nil
        guard let crop, Self.isMeaningfulCrop(crop), let image else { return }
        pushUndo()
        self.image = MarkupRenderer.cropped(image, to: crop)
        marks.removeAll()
        selectedID = nil
    }

    private static func isMeaningfulCrop(_ rect: CGRect) -> Bool {
        guard rect.width > CropMetrics.minNormalizedSize, rect.height > CropMetrics.minNormalizedSize else {
            return false
        }
        let inset: CGFloat = 0.004
        return rect.minX > inset || rect.minY > inset || rect.maxX < 1 - inset || rect.maxY < 1 - inset
    }

    private func drawCropPreview(in frame: CGRect, context: inout GraphicsContext) {
        let crop = pendingCrop ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        guard crop.width > 0.01, crop.height > 0.01 else { return }
        let rect = denormalize(crop, in: frame)
        let scale = max(viewportScale, 0.25)

        if Self.isMeaningfulCrop(crop) {
            var outside = Path()
            outside.addRect(frame)
            outside.addRect(rect)
            context.fill(
                outside,
                with: .color(.black.opacity(CropMetrics.dimOpacity)),
                style: FillStyle(eoFill: true, antialiased: true)
            )
        }

        // Rule-of-thirds grid (TikTok / Photos style).
        var grid = Path()
        for i in 1...2 {
            let x = rect.minX + rect.width * CGFloat(i) / 3
            let y = rect.minY + rect.height * CGFloat(i) / 3
            grid.move(to: CGPoint(x: x, y: rect.minY))
            grid.addLine(to: CGPoint(x: x, y: rect.maxY))
            grid.move(to: CGPoint(x: rect.minX, y: y))
            grid.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        let border = cropBorderColor
        context.stroke(grid, with: .color(cropGridColor.opacity(0.35)), lineWidth: 1 / scale)
        context.stroke(Path(rect), with: .color(border.opacity(0.9)), lineWidth: CropMetrics.borderWidth / scale)
        drawCropEdgeHandles(around: rect, context: &context, scale: scale, color: border)
    }

    /// Outer border + handles: dark in light mode; white in dark mode.
    private var cropBorderColor: Color {
        colorScheme == .dark ? .white : Color(white: 0.12)
    }

    /// Inner rule-of-thirds lines: white in both schemes so they read on the photo.
    private var cropGridColor: Color {
        .white
    }

    private func drawCropEdgeHandles(around rect: CGRect, context: inout GraphicsContext, scale: CGFloat, color: Color) {
        let arm = min(CropMetrics.handleArm, min(rect.width, rect.height) * 0.22) / scale
        let thickness = CropMetrics.handleThickness / scale
        let half = thickness / 2

        func addCorner(_ path: inout Path, at corner: CGPoint, dx: CGFloat, dy: CGFloat) {
            path.move(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
            path.addLine(to: CGPoint(x: corner.x, y: corner.y))
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
        }

        var corners = Path()
        addCorner(&corners, at: CGPoint(x: rect.minX, y: rect.minY), dx: 1, dy: 1)
        addCorner(&corners, at: CGPoint(x: rect.maxX, y: rect.minY), dx: -1, dy: 1)
        addCorner(&corners, at: CGPoint(x: rect.minX, y: rect.maxY), dx: 1, dy: -1)
        addCorner(&corners, at: CGPoint(x: rect.maxX, y: rect.maxY), dx: -1, dy: -1)

        context.stroke(corners, with: .color(color), style: StrokeStyle(lineWidth: thickness, lineCap: .square, lineJoin: .miter))

        // Mid-edge grips (Apple Photos style).
        let edgeArm = min(arm * 0.85, min(rect.width, rect.height) * 0.2)
        var edges = Path()
        edges.addRect(CGRect(x: rect.midX - edgeArm / 2, y: rect.minY - half, width: edgeArm, height: thickness))
        edges.addRect(CGRect(x: rect.midX - edgeArm / 2, y: rect.maxY - half, width: edgeArm, height: thickness))
        edges.addRect(CGRect(x: rect.minX - half, y: rect.midY - edgeArm / 2, width: thickness, height: edgeArm))
        edges.addRect(CGRect(x: rect.maxX - half, y: rect.midY - edgeArm / 2, width: thickness, height: edgeArm))
        context.fill(edges, with: .color(color))
    }

    /// How far a centered image can move up so the drawer covers empty space instead of the picture.
    private func drawerLift(in size: CGSize) -> CGFloat {
        guard identityDrawerOverlap > 0 else { return 0 }
        let frame = imageFrame(in: size)
        let topSlack = max(0, frame.minY)
        let bottomSlack = max(0, size.height - frame.maxY)
        let covered = max(0, identityDrawerOverlap - bottomSlack)
        return min(covered, topSlack)
    }

    /// Equal gap above and below the image so it clears the nav header and the tool rail the same amount.
    private static let imageChromeInset = DesignTokens.Spacing.md

    private func imageFrame(in size: CGSize) -> CGRect {
        guard let image, image.size.width > 0, image.size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let inset = Self.imageChromeInset
        let available = CGSize(
            width: size.width,
            height: max(0, size.height - inset * 2)
        )
        let scale = min(available.width / image.size.width, available.height / image.size.height)
        let width = image.size.width * scale
        let height = image.size.height * scale
        return CGRect(
            x: (size.width - width) / 2,
            y: (size.height - height) / 2,
            width: width,
            height: height
        )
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

    private func presentSpotlightSettings() {
        let spots = marks.filter { $0.kind == .spotlight }
        if selectedMark?.kind != .spotlight, spots.count == 1 {
            selectedID = spots[0].id
        }
        if let selected = marks.first(where: { $0.id == selectedID && $0.kind == .spotlight }) {
            spotlightDim = selected.dimOpacity
            spotlightBlur = selected.blurRadius
        } else if let spot = spots.last {
            spotlightDim = spot.dimOpacity
            spotlightBlur = spot.blurRadius
        }
        spotlightSettingsBaseline = AnnotationSnapshot(marks: marks, selectedID: selectedID, image: image)
        showSpotlightSettings = true
    }

    private func dismissSpotlightSettings() {
        guard showSpotlightSettings else { return }
        showSpotlightSettings = false
        guard let baseline = spotlightSettingsBaseline else { return }
        spotlightSettingsBaseline = nil
        guard baseline.marks != marks else { return }
        undoStack.append(baseline)
        if undoStack.count > 50 { undoStack.removeFirst() }
        if !redoStack.isEmpty {
            withAnimation(.spring(duration: 0.32, bounce: 0.12)) {
                redoStack.removeAll()
            }
        }
    }

    /// Darkness and blur are one effect for the whole image. With more than one spotlight, a change updates every one.
    private func applySpotlightMetrics() {
        let spotlightIDs = marks.filter { $0.kind == .spotlight }.map(\.id)
        guard !spotlightIDs.isEmpty else { return }
        let affectsAll = spotlightIDs.count > 1
        guard affectsAll || spotlightIDs.contains(where: { $0 == selectedID }) else { return }
        for index in marks.indices where marks[index].kind == .spotlight {
            if affectsAll || marks[index].id == selectedID {
                marks[index].dimOpacity = spotlightDim
                marks[index].blurRadius = spotlightBlur
            }
        }
    }

    private func drawSpotlightSuppression(in frame: CGRect, context: inout GraphicsContext) {
        let spots = marks.filter { $0.kind == .spotlight && $0.rect.width > 0.01 && $0.rect.height > 0.01 }
        guard !spots.isEmpty else { return }
        let dim = spots.map(\.dimOpacity).max() ?? 0
        let blur = spots.map(\.blurRadius).max() ?? 0
        guard dim > 0 || blur > 0 else { return }

        var outside = Path()
        outside.addRect(frame)
        for spot in spots {
            outside.addRect(denormalize(spot.rect, in: frame))
        }
        context.drawLayer { layer in
            layer.clip(to: outside, style: FillStyle(eoFill: true, antialiased: true))
            if blur > 0, let image, let blurred = spotlightBlurCache.image(for: image, radius: blur) {
                layer.draw(Image(uiImage: blurred), in: frame)
            }
            if dim > 0 {
                layer.fill(Path(frame), with: .color(.black.opacity(dim)))
            }
        }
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
            break
        case .text:
            if let rendered = TextMarkupDrawing.image(
                for: mark,
                displaySize: rect.size,
                canvasHeight: frame.height,
                maxTextWidth: frame.width * 0.86
            ) {
                let drawRect = TextMarkupDrawing.centeredDrawRect(markRect: rect, renderedSize: rendered.size)
                context.draw(Image(uiImage: rendered), in: drawRect)
            }
            if selected {
                context.stroke(Path(rect), with: .color(.white.opacity(0.9)), lineWidth: 1)
            }
        case .emoji:
            var context = context
            if mark.rotation != 0 {
                context.translateBy(x: rect.midX, y: rect.midY)
                context.rotate(by: .radians(mark.rotation))
                context.translateBy(x: -rect.midX, y: -rect.midY)
            }
            if !mark.stickerURL.isEmpty, let sticker = loadedStickers[mark.stickerURL] {
                context.draw(Image(uiImage: sticker), in: MarkupRenderer.aspectFit(sticker.size, in: rect))
            } else if mark.stickerURL.isEmpty {
                // Draw centered at a point so glyph side-bearings aren't clipped by `draw(_:in:)`.
                let fontSize = min(rect.width, rect.height) * 0.78
                context.draw(
                    Text(mark.text).font(.system(size: max(fontSize, 22))),
                    at: CGPoint(x: rect.midX, y: rect.midY),
                    anchor: .center
                )
            }
        default:
            break
        }
    }
}

private enum CropMetrics {
    /// Slight zoom-out while cropping so edge handles clear the screen chrome (TikTok / Photos).
    static let viewportScale: CGFloat = 0.88
    static let minNormalizedSize: CGFloat = 0.08
    static let dimOpacity: CGFloat = 0.5
    static let borderWidth: CGFloat = 1.5
    static let handleArm: CGFloat = 22
    static let handleThickness: CGFloat = 3.5
}

private enum SpotlightHandle: CaseIterable {
    case topLeft, top, topRight
    case left, right
    case bottomLeft, bottom, bottomRight

    /// Finger target, in screen points. Divided by the canvas zoom so it stays the same size on screen.
    static let hitRadius: CGFloat = 28
    static let displayRadius: CGFloat = 6.5

    func point(on rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    var movesMinX: Bool { self == .topLeft || self == .left || self == .bottomLeft }
    var movesMaxX: Bool { self == .topRight || self == .right || self == .bottomRight }
    var movesMinY: Bool { self == .topLeft || self == .top || self == .topRight }
    var movesMaxY: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
}

/// Tracks active fingers so a second touch can cancel one-finger drawing before pinch/pan begin.
private final class AnnotationGestureView: UIView {
    var onActiveTouchCountChange: ((Int) -> Void)?
    private(set) var activeTouchCount = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        reportActiveTouches(in: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        reportActiveTouches(in: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        reportActiveTouches(in: event)
    }

    private func reportActiveTouches(in event: UIEvent?) {
        let count = event?.touches(for: self)?.filter { $0.phase != .ended && $0.phase != .cancelled }.count
            ?? event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count
            ?? 0
        activeTouchCount = count
        onActiveTouchCountChange?(count)
    }
}

/// Pinch zooms the canvas, or scales and rotates a sticker under the fingers. Two-finger pan moves the canvas. One-finger drags stay on the annotation tools.
private struct AnnotationViewportGesture: UIViewRepresentable {
    @Binding var scale: CGFloat
    @Binding var offset: CGSize
    var canvasSize: CGSize
    var imageFrame: CGRect
    var stickerTransformTarget: (CGPoint) -> UUID?
    /// Sticker id, cumulative scale, cumulative rotation in radians, state.
    var onStickerTransform: (UUID, CGFloat, CGFloat, UIGestureRecognizer.State) -> Void
    var onDragChanged: (CGPoint, CGPoint) -> Void
    var onDragEnded: (CGPoint, CGPoint) -> Void
    var onDragCancelled: () -> Void

    func makeUIView(context: Context) -> AnnotationGestureView {
        let view = AnnotationGestureView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        view.onActiveTouchCountChange = { [weak coordinator = context.coordinator] count in
            coordinator?.activeTouchCountDidChange(count)
        }
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pinch(_:)))
        let rotate = UIRotationGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.rotate(_:)))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        let draw = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.draw(_:)))
        draw.minimumPressDuration = 0
        draw.allowableMovement = .greatestFiniteMagnitude
        draw.numberOfTouchesRequired = 1
        // Keep touches flowing so a second finger can cancel draw and start pinch/pan.
        pinch.cancelsTouchesInView = false
        rotate.cancelsTouchesInView = false
        pan.cancelsTouchesInView = false
        draw.cancelsTouchesInView = false
        pinch.delegate = context.coordinator
        rotate.delegate = context.coordinator
        pan.delegate = context.coordinator
        draw.delegate = context.coordinator
        view.addGestureRecognizer(pinch)
        view.addGestureRecognizer(rotate)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(draw)
        context.coordinator.pinch = pinch
        context.coordinator.rotate = rotate
        context.coordinator.pan = pan
        context.coordinator.draw = draw
        return view
    }

    func updateUIView(_ uiView: AnnotationGestureView, context: Context) {
        context.coordinator.scale = $scale
        context.coordinator.offset = $offset
        context.coordinator.canvasSize = canvasSize
        context.coordinator.imageFrame = imageFrame
        context.coordinator.stickerTransformTarget = stickerTransformTarget
        context.coordinator.onStickerTransform = onStickerTransform
        context.coordinator.onDragChanged = onDragChanged
        context.coordinator.onDragEnded = onDragEnded
        context.coordinator.onDragCancelled = onDragCancelled
        uiView.onActiveTouchCountChange = { [weak coordinator = context.coordinator] count in
            coordinator?.activeTouchCountDidChange(count)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(scale: $scale, offset: $offset)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var scale: Binding<CGFloat>
        var offset: Binding<CGSize>
        var canvasSize: CGSize = .zero
        var imageFrame: CGRect = .zero
        var stickerTransformTarget: (CGPoint) -> UUID? = { _ in nil }
        var onStickerTransform: (UUID, CGFloat, CGFloat, UIGestureRecognizer.State) -> Void = { _, _, _, _ in }
        var onDragChanged: (CGPoint, CGPoint) -> Void = { _, _ in }
        var onDragEnded: (CGPoint, CGPoint) -> Void = { _, _ in }
        var onDragCancelled: () -> Void = {}
        weak var pinch: UIPinchGestureRecognizer?
        weak var rotate: UIRotationGestureRecognizer?
        weak var pan: UIPanGestureRecognizer?
        weak var draw: UILongPressGestureRecognizer?
        private var sessionScale: CGFloat = 1
        private var sessionOffset: CGSize = .zero
        private var pinchContent: CGPoint = .zero
        private var dragStart: CGPoint = .zero
        private var drawing = false
        /// Pinch and rotation share one sticker session; it ends once both recognizers have let go.
        private var stickerID: UUID?
        private var stickerScale: CGFloat = 1
        private var stickerRotation: CGFloat = 0
        private var stickerPinching = false
        private var stickerRotating = false
        private var stickerCancelled = false
        private var canvasZooming = false

        init(scale: Binding<CGFloat>, offset: Binding<CGSize>) {
            self.scale = scale
            self.offset = offset
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // Let pinch/pan start even if the one-finger draw recognizer already claimed the first touch.
            true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === draw {
                let multiTouch = (pinch?.numberOfTouches ?? 0) >= 2
                    || (pan?.numberOfTouches ?? 0) >= 2
                    || (gestureRecognizer.view as? AnnotationGestureView)?.activeTouchCount ?? 0 >= 2
                return !multiTouch && stickerID == nil
            }
            if gestureRecognizer === pinch || gestureRecognizer === rotate || gestureRecognizer === pan {
                cancelDraw()
            }
            return true
        }

        func activeTouchCountDidChange(_ count: Int) {
            if count >= 2 {
                cancelDraw()
            }
        }

        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                cancelDraw()
                if joinStickerSession(at: gesture.location(in: gesture.view)) {
                    stickerPinching = true
                    return
                }
                canvasZooming = true
                sessionScale = scale.wrappedValue
                sessionOffset = offset.wrappedValue
                pinchContent = contentPoint(gesture.location(in: gesture.view), scale: scale.wrappedValue, offset: offset.wrappedValue)
            case .changed:
                if stickerPinching {
                    stickerScale = gesture.scale
                    updateStickerSession()
                    return
                }
                guard canvasZooming else { return }
                let next = min(max(sessionScale * gesture.scale, 1), 6)
                scale.wrappedValue = next
                offset.wrappedValue = clamped(offsetPlacing(pinchContent, at: gesture.location(in: gesture.view), scale: next))
            case .ended, .cancelled, .failed:
                if stickerPinching {
                    stickerPinching = false
                    leaveStickerSession(state: gesture.state)
                    resyncPan(in: gesture.view)
                    return
                }
                canvasZooming = false
                offset.wrappedValue = clamped(offset.wrappedValue)
                resyncPan(in: gesture.view)
            default:
                break
            }
        }

        @objc func rotate(_ gesture: UIRotationGestureRecognizer) {
            switch gesture.state {
            case .began:
                cancelDraw()
                // The canvas never rotates, so a twist during canvas zoom is ignored.
                guard !canvasZooming else { return }
                if joinStickerSession(at: gesture.location(in: gesture.view)) {
                    stickerRotating = true
                }
            case .changed:
                guard stickerRotating else { return }
                stickerRotation = gesture.rotation
                updateStickerSession()
            case .ended, .cancelled, .failed:
                guard stickerRotating else { return }
                stickerRotating = false
                leaveStickerSession(state: gesture.state)
                resyncPan(in: gesture.view)
            default:
                break
            }
        }

        /// Starts a sticker session, or joins the one the other recognizer already started. False means no sticker is under the fingers.
        private func joinStickerSession(at point: CGPoint) -> Bool {
            if stickerID != nil { return true }
            let location = contentPoint(point, scale: scale.wrappedValue, offset: offset.wrappedValue)
            guard let id = stickerTransformTarget(normalized(location)) else { return false }
            stickerID = id
            stickerScale = 1
            stickerRotation = 0
            stickerCancelled = false
            onStickerTransform(id, 1, 0, .began)
            return true
        }

        private func updateStickerSession() {
            guard let id = stickerID else { return }
            onStickerTransform(id, stickerScale, stickerRotation, .changed)
        }

        private func leaveStickerSession(state: UIGestureRecognizer.State) {
            if state == .cancelled || state == .failed { stickerCancelled = true }
            guard let id = stickerID, !stickerPinching, !stickerRotating else { return }
            onStickerTransform(id, stickerScale, stickerRotation, stickerCancelled ? .cancelled : .ended)
            stickerID = nil
        }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            guard stickerID == nil else { return }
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
            if (gesture.view as? AnnotationGestureView)?.activeTouchCount ?? gesture.numberOfTouches >= 2 {
                cancelDraw()
                return
            }
            let location = gesture.location(in: gesture.view)
            switch gesture.state {
            case .began:
                drawing = true
                dragStart = location
                onDragChanged(dragStart, location)
            case .changed:
                guard drawing else { return }
                onDragChanged(dragStart, location)
            case .ended:
                guard drawing else { return }
                drawing = false
                onDragEnded(dragStart, location)
            case .cancelled, .failed:
                if drawing {
                    drawing = false
                    onDragCancelled()
                }
            default:
                break
            }
        }

        private func cancelDraw() {
            guard drawing || draw?.state == .began || draw?.state == .changed else { return }
            drawing = false
            if let draw, draw.state == .began || draw.state == .changed {
                draw.isEnabled = false
                draw.isEnabled = true
            }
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

private final class SpotlightBlurCache {
    private var source: UIImage?
    private var radius: CGFloat = -1
    private var rendered: UIImage?

    func image(for source: UIImage, radius: CGFloat) -> UIImage? {
        guard radius > 0 else { return nil }
        if self.source === source, self.radius == radius, let rendered {
            return rendered
        }
        let image = MarkupRenderer.blurred(source, radius: radius)
        self.source = source
        self.radius = radius
        rendered = image
        return image
    }
}
