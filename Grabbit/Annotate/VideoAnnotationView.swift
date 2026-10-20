//
//  VideoAnnotationView.swift
//  Grabbit
//

import AVFoundation
import SwiftUI
import AVKit
import UIKit

private struct VideoSelectPressState {
    var hitID: UUID?
    var canDelete: Bool
    var moved = false
    var toasted = false
}

struct VideoAnnotationView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let entryID: UUID

    @State private var player: AVPlayer?
    @State private var duration: Double = 1
    @State private var currentTime: Double = 0
    @State private var marks: [Markup] = []
    @State private var tool: AnnotationTool = .select
    @State private var selectedID: UUID?
    @State private var liveRect: CGRect?
    @State private var composingText = false
    @State private var editingTextID: UUID?
    @State private var textDraft = ""
    @State private var textColor: UInt32 = 0xFFFFFF
    @State private var textFont: TextFontStyle = .sans
    @State private var textAlign: TextAlignmentStyle = .center
    @State private var textFill: TextBackgroundStyle = .none
    @State private var textAnchor = CGPoint(x: 0.5, y: 0.5)
    @State private var textStageSize: CGSize = .zero
    @State private var sharing = false
    @State private var shareError: String?
    @State private var sharePayload: SharePayload?
    @State private var isPlaying = false
    @State private var timeObserver: Any?
    @State private var undoStack: [AnnotationSnapshot] = []
    @State private var redoStack: [AnnotationSnapshot] = []
    @State private var showIdentityDrawer = false
    @State private var deleteToastMarkID: UUID?
    @State private var selectPress: VideoSelectPressState?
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
                        imageSize: nil,
                        fillsBounds: true
                    ) {
                        if let player {
                            VideoPlayer(player: player)
                        }
                    }
                    .onPreferenceChange(TextStageSizeKey.self) { textStageSize = $0 }
                } else {
                    ZStack(alignment: .bottom) {
                        ZStack {
                            if let player {
                                VideoPlayer(player: player)
                                    .scaleEffect(activeZoomScale, anchor: activeZoomAnchor)
                                    .allowsHitTesting(false)
                            }
                            GeometryReader { proxy in
                                let frame = CGRect(origin: .zero, size: proxy.size)
                                ZStack {
                                    Canvas { context, _ in
                                        for mark in visibleMarks where mark.kind == .text {
                                            let rect = denormalize(mark.rect, in: frame)
                                            if let rendered = TextMarkupDrawing.image(
                                                for: mark,
                                                displaySize: rect.size,
                                                canvasHeight: frame.height,
                                                maxTextWidth: frame.width * 0.86
                                            ) {
                                                let drawRect = TextMarkupDrawing.centeredDrawRect(markRect: rect, renderedSize: rendered.size)
                                                context.draw(Image(uiImage: rendered), in: drawRect)
                                            }
                                        }
                                        for mark in visibleMarks where mark.kind == .zoom {
                                            let rect = denormalize(mark.rect, in: frame)
                                            context.stroke(Path(rect), with: .color(.white), lineWidth: mark.id == selectedID ? 2.5 : 1.5)
                                        }
                                        if let liveRect {
                                            context.stroke(Path(denormalize(liveRect, in: frame)), with: .color(.white), lineWidth: 1.5)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                    .gesture(drag(in: proxy.size))
                                    .allowsHitTesting(deleteToastMarkID == nil)

                                    if let toastMark = deleteToastMark {
                                        Color.clear
                                            .contentShape(Rectangle())
                                            .onTapGesture { dismissDeleteToast() }
                                        AnnotationDeleteToast(action: deleteSelectedMark)
                                            .position(deleteToastPosition(for: toastMark, in: frame))
                                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                                    }
                                }
                                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: deleteToastMarkID)
                            }
                        }
                        .background(Color.black)

                        VStack(spacing: 8) {
                            timeline
                                .padding(.horizontal, DesignTokens.Spacing.lg)
                            if !showIdentityDrawer {
                                annotationTools
                            }
                        }
                        .modifier(IdentityDrawerClearance())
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
                        Button {
                            dismiss()
                        } label: {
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
                            .disabled(undoStack.isEmpty)
                            Button(action: redo) {
                                Image(systemName: "arrow.uturn.forward")
                            }
                            .accessibilityLabel("Redo")
                            .disabled(redoStack.isEmpty)
                            Menu {
                                Button(sharing ? "Sharing…" : "Share") {
                                    Task { await shareAnnotated() }
                                }
                                .disabled(sharing)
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
            .alert("Share", isPresented: Binding(get: { shareError != nil }, set: { if !$0 { shareError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(shareError ?? "")
            }
            .captureIdentityDrawer(isPresented: $showIdentityDrawer, entryID: entryID)
            .onChange(of: composingText) { _, composing in
                if composing {
                    showIdentityDrawer = false
                    dismissDeleteToast()
                }
            }
            .onAppear(perform: load)
            .onDisappear(perform: teardown)
        }
    }

    private var timeline: some View {
        VStack(spacing: 8) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Button(action: togglePlayback) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
                .disabled(player == nil)

                Slider(value: $currentTime, in: 0...max(duration, 0.1)) { editing in
                    guard let player else { return }
                    if editing {
                        if isPlaying {
                            player.pause()
                            isPlaying = false
                        }
                    } else {
                        player.seek(to: CMTime(seconds: currentTime, preferredTimescale: 600))
                    }
                }
                .tint(DesignTokens.Color.primaryBright)
            }
            if let selected = selectedMark {
                VStack(spacing: 8) {
                    HStack {
                        Text("Start")
                        Slider(value: startBinding(selected), in: 0...max(duration, 0.1)) { editing in
                            recordSliderEdit(editing)
                        }
                        Text("Length")
                        Slider(value: durationBinding(selected), in: 0.2...max(duration, 0.2)) { editing in
                            recordSliderEdit(editing)
                        }
                    }
                    if selected.kind == .zoom {
                        HStack {
                            Text("Zoom")
                            Slider(value: zoomScaleBinding(selected), in: 1.25...4) { editing in
                                recordSliderEdit(editing)
                            }
                        }
                    }
                }
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Color.textPrimary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(DesignTokens.Color.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var annotationTools: some View {
        GrabbitToolRail(
            items: AnnotationTool.videoTools.map { GrabbitToolItem($0) },
            selectedID: tool == .zoom ? AnnotationTool.zoom.rawValue : nil,
            onSelect: { id in
                guard let item = AnnotationTool(rawValue: id) else { return }
                switch item {
                case .text:
                    beginNewText()
                case .zoom:
                    tool = tool == .zoom ? .select : .zoom
                default:
                    break
                }
            },
            chrome: .bottomBar
        )
    }

    private func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if currentTime >= duration - 0.05 {
                player.seek(to: .zero) { _ in
                    player.play()
                    isPlaying = true
                }
            } else {
                player.play()
                isPlaying = true
            }
        }
    }

    private var visibleMarks: [Markup] {
        marks.filter { $0.isVisible(at: currentTime) }
    }

    private var selectedMark: Markup? {
        marks.first { $0.id == selectedID }
    }

    private var deleteToastMark: Markup? {
        guard let deleteToastMarkID else { return nil }
        return marks.first { $0.id == deleteToastMarkID }
    }

    private static func isDeletableKind(_ kind: AnnotationTool) -> Bool {
        kind == .text || kind == .zoom
    }

    private func deleteSelectedMark() {
        let id = deleteToastMarkID ?? selectedID
        guard let id, let mark = marks.first(where: { $0.id == id }), Self.isDeletableKind(mark.kind) else { return }
        pushUndo()
        marks.removeAll { $0.id == id }
        selectedID = nil
        dismissDeleteToast()
    }

    private func dismissDeleteToast() {
        deleteHoldTask?.cancel()
        deleteHoldTask = nil
        deleteToastMarkID = nil
        selectPress = nil
    }

    private func deleteToastPosition(for mark: Markup, in frame: CGRect) -> CGPoint {
        let rect = denormalize(mark.rect, in: frame)
        return CGPoint(x: rect.midX, y: max(rect.minY - 28, frame.minY + 8))
    }

    private var activeZoomScale: CGFloat {
        visibleMarks.last { $0.kind == .zoom }?.zoomScale ?? 1
    }

    private var activeZoomAnchor: UnitPoint {
        guard let zoom = visibleMarks.last(where: { $0.kind == .zoom }) else { return .center }
        return UnitPoint(x: zoom.rect.midX, y: zoom.rect.midY)
    }

    private func load() {
        guard let entry = library.entry(id: entryID) else { return }
        PerFieldSuggestionStore.shared.prepare(entryID: entryID, library: library)
        let item = AVPlayerItem(url: entry.fileURL)
        let player = AVPlayer(playerItem: item)
        self.player = player
        Task {
            let asset = AVURLAsset(url: entry.fileURL)
            let seconds = (try? await asset.load(.duration).seconds) ?? 1
            duration = seconds.isFinite ? seconds : 1
        }
        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [player] time in
            currentTime = time.seconds
            let ended = duration > 0 && time.seconds >= duration - 0.05
            if ended, player.rate != 0 {
                player.pause()
                isPlaying = false
            } else {
                isPlaying = player.rate != 0
            }
        }
    }

    private func teardown() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        player?.pause()
        isPlaying = false
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let viewDistance = hypot(
                    value.location.x - value.startLocation.x,
                    value.location.y - value.startLocation.y
                )
                if tool == .select {
                    if selectPress == nil {
                        armSelectPress(at: normalize(value.startLocation, in: size))
                    }
                    if viewDistance > 12 {
                        selectPress?.moved = true
                        deleteHoldTask?.cancel()
                        deleteHoldTask = nil
                        if deleteToastMarkID != nil {
                            dismissDeleteToast()
                        }
                    }
                    return
                }
                guard tool == .zoom else { return }
                let start = normalize(value.startLocation, in: size)
                let current = normalize(value.location, in: size)
                liveRect = CGRect(
                    x: min(start.x, current.x),
                    y: min(start.y, current.y),
                    width: abs(current.x - start.x),
                    height: abs(current.y - start.y)
                )
            }
            .onEnded { value in
                let toasted = selectPress?.toasted == true
                let end = normalize(value.location, in: size)
                let start = normalize(value.startLocation, in: size)
                let distance = hypot(end.x - start.x, end.y - start.y)
                switch tool {
                case .zoom:
                    if let liveRect, liveRect.width > 0.02, liveRect.height > 0.02 {
                        pushUndo()
                        let mark = Markup(
                            kind: .zoom,
                            rect: liveRect,
                            startTime: currentTime,
                            visibleDuration: min(2, max(0.4, duration - currentTime)),
                            zoomScale: 2
                        )
                        marks.append(mark)
                        selectedID = mark.id
                    }
                case .select:
                    if toasted {
                        selectPress = nil
                        deleteHoldTask?.cancel()
                        deleteHoldTask = nil
                        break
                    }
                    if distance < 0.03 {
                        let hit = marks.reversed().first { $0.isVisible(at: currentTime) && $0.contains(end) }
                        if let hit, hit.kind == .text, hit.id == selectedID {
                            dismissDeleteToast()
                            beginEditing(hit)
                        } else {
                            selectedID = hit?.id
                            if hit?.id != deleteToastMarkID {
                                dismissDeleteToast()
                            }
                        }
                    }
                    selectPress = nil
                    deleteHoldTask?.cancel()
                    deleteHoldTask = nil
                default:
                    break
                }
                liveRect = nil
            }
    }

    private func armSelectPress(at normStart: CGPoint) {
        let hit = marks.reversed().first { $0.isVisible(at: currentTime) && $0.contains(normStart) }
        let canDelete = hit.map { Self.isDeletableKind($0.kind) } ?? false
        selectPress = VideoSelectPressState(hitID: hit?.id, canDelete: canDelete)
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
        let canvas = textStageSize.width > 1 ? textStageSize : CGSize(width: 390, height: 700)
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
                var mark = Markup(
                    kind: .text,
                    rect: rect,
                    text: trimmed,
                    color: textColor,
                    startTime: currentTime,
                    visibleDuration: min(3, max(0.4, duration - currentTime))
                )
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

    private func shareAnnotated() async {
        guard let entry = library.entry(id: entryID) else { return }
        sharing = true
        defer { sharing = false }
        do {
            let url = try await AnnotatedVideoExporter.export(sourceURL: entry.fileURL, marks: marks)
            if url != entry.fileURL {
                _ = library.addRecording(at: url, name: url.lastPathComponent)
            }
            sharePayload = SharePayload(items: [url])
        } catch {
            shareError = error.localizedDescription
        }
    }

    private func pushUndo() {
        let snapshot = AnnotationSnapshot(marks: marks, selectedID: selectedID)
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
        guard let last = undoStack.last, last.marks == marks else { return }
        undoStack.removeLast()
    }

    private func recordSliderEdit(_ editing: Bool) {
        if editing {
            pushUndo()
        } else {
            dropNoOpUndo()
        }
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        let current = AnnotationSnapshot(marks: marks, selectedID: selectedID)
        withAnimation(.spring(duration: 0.32, bounce: 0.12)) {
            redoStack.append(current)
        }
        marks = previous.marks
        selectedID = previous.selectedID
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        let current = AnnotationSnapshot(marks: marks, selectedID: selectedID)
        undoStack.append(current)
        marks = next.marks
        selectedID = next.selectedID
    }

    private func startBinding(_ mark: Markup) -> Binding<Double> {
        Binding(
            get: { marks.first { $0.id == mark.id }?.startTime ?? 0 },
            set: { newValue in
                if let index = marks.firstIndex(where: { $0.id == mark.id }) {
                    marks[index].startTime = newValue
                }
            }
        )
    }

    private func durationBinding(_ mark: Markup) -> Binding<Double> {
        Binding(
            get: { marks.first { $0.id == mark.id }?.visibleDuration ?? 2 },
            set: { newValue in
                if let index = marks.firstIndex(where: { $0.id == mark.id }) {
                    marks[index].visibleDuration = newValue
                }
            }
        )
    }

    private func zoomScaleBinding(_ mark: Markup) -> Binding<Double> {
        Binding(
            get: { Double(marks.first { $0.id == mark.id }?.zoomScale ?? 2) },
            set: { newValue in
                if let index = marks.firstIndex(where: { $0.id == mark.id }) {
                    marks[index].zoomScale = CGFloat(newValue)
                }
            }
        )
    }

    private func normalize(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(point.x / max(size.width, 1), 0), 1),
            y: min(max(point.y / max(size.height, 1), 0), 1)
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
}
