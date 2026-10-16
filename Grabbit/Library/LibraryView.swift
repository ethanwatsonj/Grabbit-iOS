//
//  LibraryView.swift
//  Grabbit
//

import PhotosUI
import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var projectFilter: String?
    @State private var showSettings = false
    @State private var organizeSession: OrganizeSession?
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var annotateID: UUID?
    @State private var renameTarget: LibraryEntry?
    @State private var renameText = ""
    @State private var tagTarget: LibraryEntry?
    @State private var tagText = ""
    @State private var renameProjectFrom: String?
    @State private var renameProjectText = ""
    @State private var density: LibraryDensity = .pair
    @State private var pinchStepped = false
    /// Card kept fully visible while the grid opens from one column to two.
    @State private var pairRevealAnchor: UUID?
    /// 0 hides every other card, then eases to 1 over the shrink.
    @State private var pairCompanionOpacity: Double = 1
    @State private var suppressCompanionMotion = false
    @State private var pairRevealGeneration = 0
    @State private var scrolledID: UUID?
    /// Top-leading card to keep on screen while a column change relayouts the grid.
    @State private var preservedScrollAnchor: UUID?
    @State private var preservingScrollAnchor = false
    @State private var scrollAnchorGeneration = 0
    /// Last real top-leading card, used if the scroll binding flickers during a pinch.
    @State private var lastStableScrollID: UUID?
    @State private var showNewProject = false
    @State private var newProjectText = ""
    @State private var showMediaPicker = false
    @State private var mediaItems: [PhotosPickerItem] = []
    @State private var bottomSafeInset: CGFloat = 0

    private var visibleEntries: [LibraryEntry] {
        library.entries(in: projectFilter)
    }

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: DesignTokens.Spacing.sm, alignment: .top),
            count: density.columnCount
        )
    }

    var body: some View {
        NavigationStack {
            libraryWithSheets
        }
    }

    private var captureList: some View {
        VStack(spacing: 0) {
            projectChips
            if visibleEntries.isEmpty {
                ContentUnavailableView(
                    "No captures",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text("Screenshots and recordings from the share sheet, screen recording, an attached folder, or the Photos Screenshots album show up here.")
                )
            } else {
                ScrollView(.vertical) {
                    LazyVGrid(columns: gridColumns, spacing: DesignTokens.Spacing.sm) {
                        ForEach(visibleEntries) { entry in
                            captureCard(entry)
                                .geometryGroup()
                                .modifier(PairCompanionFade(
                                    fades: fadesPairCompanion(entry.id),
                                    opacity: pairCompanionOpacity,
                                    suppressLayout: suppressCompanionMotion && fadesPairCompanion(entry.id),
                                    density: density
                                ))
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, DesignTokens.Spacing.sm)
                    .animation(LibraryMotion.density, value: density)
                }
                .contentMargins(.horizontal, DesignTokens.Spacing.md, for: .scrollContent)
                // Pin to leading-column IDs so multi-column scrollPosition never shifts the grid left.
                .scrollPosition(id: $scrolledID, anchor: .topLeading)
                .transaction(value: isSelecting) { transaction in
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
                .simultaneousGesture(pinchToChangeDensity)
                .onChange(of: scrolledID) { _, newID in
                    restoreOrPinScrollAnchor()
                    if !preservingScrollAnchor,
                       let newID,
                       newID == leadingColumnID(near: newID, columns: density.columnCount) {
                        lastStableScrollID = newID
                    }
                    warmNearbyThumbnails()
                }
                .onChange(of: density) { _, _ in
                    restoreOrPinScrollAnchor()
                    warmNearbyThumbnails()
                }
                .onChange(of: projectFilter) { _, _ in
                    pinScrollIDToLeadingColumn()
                    warmNearbyThumbnails()
                }
                .onAppear {
                    pinScrollIDToLeadingColumn()
                    warmNearbyThumbnails()
                }
                .sensoryFeedback(.selection, trigger: density)
            }
        }
    }

    private var libraryChrome: some View {
        VStack(spacing: 0) {
            GrabbitTopBar(title: navigationTitle) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Settings")
            } trailing: {
                Button(isSelecting ? "Cancel" : "Select", action: toggleSelecting)
                    .font(DesignTokens.Typography.font(size: 15, weight: .regular))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .padding(.trailing, DesignTokens.Spacing.md)
                    .frame(minHeight: 44)
                    .opacity(visibleEntries.isEmpty && !isSelecting ? 0.4 : 1)
                    .disabled(visibleEntries.isEmpty && !isSelecting)
            }
            captureList
        }
            .background(DesignTokens.Color.background.ignoresSafeArea(edges: [.top, .bottom]))
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isSelecting, !selectedIDs.isEmpty {
                    organizeBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: selectedIDs.isEmpty)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.safeAreaInsets.bottom
            } action: { _, inset in
                bottomSafeInset = inset
            }
    }

    private func toggleSelecting() {
        if isSelecting {
            isSelecting = false
            selectedIDs.removeAll()
        } else {
            isSelecting = true
        }
    }

    private var libraryWithOverlays: some View {
        libraryChrome
            .overlay(alignment: .bottomTrailing) {
                if !isSelecting {
                    addButton
                        .padding(.trailing, DesignTokens.Spacing.lg)
                        .padding(.bottom, DesignTokens.Spacing.lg)
                        .offset(y: bottomSafeInset)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: isSelecting)
            .photosPicker(
                isPresented: $showMediaPicker,
                selection: $mediaItems,
                matching: .any(of: [.images, .videos])
            )
            .onChange(of: mediaItems) { _, items in
                importPickedItems(items)
            }
            .overlay { newProjectScrim }
            .overlay(alignment: .bottom) { newProjectDrawer }
            .animation(.spring(response: 0.34, dampingFraction: 0.9), value: showNewProject)
    }

    @ViewBuilder
    private var newProjectScrim: some View {
        if showNewProject {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture(perform: dismissNewProject)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var newProjectDrawer: some View {
        if showNewProject {
            NewProjectDrawer(
                name: $newProjectText,
                onCancel: dismissNewProject,
                onAdd: addNewProject
            )
            .transition(.move(edge: .bottom))
        }
    }

    private var libraryWithSheets: some View {
        libraryWithOverlays
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .onChange(of: library.showPhotoScreenshots) { _, shown in
                clearMissingProjectFilter(shown: shown)
            }
            .sheet(item: $organizeSession) { session in
                OrganizeSheet(entryIDs: session.entryIDs)
            }
            .fullScreenCover(item: annotateBinding) { entry in
                annotationCover(for: entry)
            }
            .alert("Rename", isPresented: renamePresented) {
                TextField("Name", text: $renameText)
                Button("Save", action: saveRename)
                Button("Cancel", role: .cancel) {}
            }
            .alert("Custom tag", isPresented: tagPresented) {
                TextField("Tag", text: $tagText)
                Button("Add", action: saveTag)
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename project", isPresented: projectRenamePresented) {
                TextField("Project", text: $renameProjectText)
                Button("Save", action: saveProjectRename)
                Button("Cancel", role: .cancel) {}
            }
    }

    @ViewBuilder
    private func annotationCover(for entry: LibraryEntry) -> some View {
        if entry.isRecording {
            VideoAnnotationView(entryID: entry.id)
        } else {
            ScreenshotAnnotationView(entryID: entry.id)
        }
    }

    private func dismissNewProject() {
        newProjectText = ""
        showNewProject = false
    }

    private func addNewProject() {
        if let name = library.createProject(named: newProjectText) {
            projectFilter = name
        }
        dismissNewProject()
    }

    private func importPickedItems(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let project = projectFilter
        mediaItems = []
        Task {
            for item in items {
                await importPickedMedia(item, into: project)
            }
        }
    }

    private func clearMissingProjectFilter(shown: Bool) {
        guard !shown, let projectFilter else { return }
        let stillListed = library.projectNames.contains {
            $0.caseInsensitiveCompare(projectFilter) == .orderedSame
        }
        if !stillListed { self.projectFilter = nil }
    }

    private func saveRename() {
        if let renameTarget {
            _ = library.rename(id: renameTarget.id, to: renameText)
        }
    }

    private func saveTag() {
        if let tagTarget {
            library.addCustomTag(id: tagTarget.id, name: tagText)
        }
    }

    private func saveProjectRename() {
        if let renameProjectFrom {
            _ = library.renameProject(from: renameProjectFrom, to: renameProjectText)
        }
    }

    private var addButton: some View {
        Menu {
            Button("Add project", systemImage: "folder.badge.plus") {
                newProjectText = ""
                showNewProject = true
            }
            Button("Add media", systemImage: "photo.badge.plus") {
                showMediaPicker = true
            }
        } label: {
            GrabbitAddButtonLabel()
        }
        .accessibilityLabel("Add")
    }

    private func importPickedMedia(_ item: PhotosPickerItem, into project: String?) async {
        guard let media = try? await item.loadTransferable(type: PickedMediaFile.self) else { return }
        defer { try? FileManager.default.removeItem(at: media.url) }
        guard let entry = library.importFile(at: media.url) else { return }
        if let project {
            _ = library.setProject(id: entry.id, name: project)
        }
    }

    private var projectChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                chip("All", selected: projectFilter == nil) { projectFilter = nil }
                ForEach(library.projectNames, id: \.self) { name in
                    chip(name, selected: projectFilter == name) { projectFilter = name }
                        .contextMenu {
                            Button("Rename project") {
                                renameProjectFrom = name
                                renameProjectText = name
                            }
                        }
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
            .padding(.top, DesignTokens.Spacing.xs)
            .padding(.bottom, DesignTokens.Spacing.sm)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DesignTokens.Color.separator)
                .frame(height: 1)
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DesignTokens.Typography.font(size: 13, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .background(
                    selected
                        ? DesignTokens.Color.textPrimary.opacity(0.08)
                        : DesignTokens.Color.surface,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private var pinchToChangeDensity: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                guard !pinchStepped, let next = density.stepped(byMagnification: scale) else { return }
                pinchStepped = true
                let focalID = scrolledID ?? lastStableScrollID
                if density == .single, next == .pair {
                    pairRevealGeneration += 1
                    let generation = pairRevealGeneration
                    pairRevealAnchor = focalID ?? visibleEntries.first?.id
                    suppressCompanionMotion = true
                    var hidden = Transaction()
                    hidden.disablesAnimations = true
                    withTransaction(hidden) {
                        pairCompanionOpacity = 0
                    }
                    Task { @MainActor in
                        await Task.yield()
                        guard generation == pairRevealGeneration else { return }
                        withAnimation(LibraryMotion.companionReveal) {
                            pairCompanionOpacity = 1
                        }
                        try? await Task.sleep(for: .milliseconds(LibraryMotion.companionHold))
                        guard generation == pairRevealGeneration else { return }
                        suppressCompanionMotion = false
                        pairRevealAnchor = nil
                    }
                } else {
                    pairRevealGeneration += 1
                    pairRevealAnchor = nil
                    pairCompanionOpacity = 1
                    suppressCompanionMotion = false
                }
                let anchor = leadingColumnID(near: focalID, columns: next.columnCount)
                preserveScrollAnchor(anchor, alongsideDensity: next)
            }
            .onEnded { _ in
                pinchStepped = false
            }
    }

    private var navigationTitle: String {
        projectFilter ?? "Grabbit"
    }

    private var selectedFileURLs: [URL] {
        visibleEntries
            .filter { selectedIDs.contains($0.id) }
            .map(\.fileURL)
    }

    private var organizeBar: some View {
        ZStack {
            Text("\(selectedIDs.count) selected")
                .font(DesignTokens.Typography.label)
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .lineLimit(1)

            HStack(spacing: DesignTokens.Spacing.md) {
                ShareLink(items: selectedFileURLs) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Share")
                Spacer(minLength: 0)
                Button("Tidy") {
                    let ids = visibleEntries.map(\.id).filter { selectedIDs.contains($0) }
                    guard !ids.isEmpty else { return }
                    organizeSession = OrganizeSession(entryIDs: ids)
                }
                .buttonStyle(GrabbitButtonStyle(prominent: true))
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .background(.ultraThinMaterial)
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func captureCard(_ entry: LibraryEntry) -> some View {
        captureButton(entry)
            .contextMenu {
                if !isSelecting {
                    Button("Tidy") { organizeSession = OrganizeSession(entryIDs: [entry.id]) }
                    Button("Rename") {
                        renameTarget = entry
                        renameText = entry.displayName
                    }
                    Button("Add tag") {
                        tagTarget = entry
                        tagText = ""
                    }
                    if let project = entry.projectTag {
                        Button("Remove project", role: .destructive) {
                            library.removeTag(id: entry.id, tagID: project.id)
                        }
                    }
                    Button("Delete", role: .destructive) {
                        library.delete(id: entry.id)
                    }
                }
            }
    }

    private func captureButton(_ entry: LibraryEntry) -> some View {
        Button {
            if isSelecting {
                toggleSelection(entry.id)
            } else {
                annotateID = entry.id
            }
        } label: {
            VStack(alignment: .leading, spacing: density.showsCaption ? 6 : 0) {
                thumbnail(entry)
                if density.showsCaption {
                    Text(entry.displayName)
                        .font(DesignTokens.Typography.font(size: 13, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if isSelecting, selectedIDs.contains(entry.id) {
                    selectionBadge
                        .padding(6)
                }
            }
        }
        .buttonStyle(.plain)
    }

    /// Cards other than the one on screen fade in when the grid opens from one column to two.
    private func fadesPairCompanion(_ id: UUID) -> Bool {
        guard density == .pair, let pairRevealAnchor else { return false }
        return id != pairRevealAnchor
    }

    private var selectionBadge: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 22, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(DesignTokens.Color.textOnPrimary, DesignTokens.Color.primary)
            .accessibilityLabel("Selected")
    }

    /// Keeps the card at the top-left on screen while the column count changes.
    /// A density relayout can momentarily clear `scrolledID`; pinning that empty value used to jump to the first item.
    private func preserveScrollAnchor(_ anchor: UUID?, alongsideDensity next: LibraryDensity) {
        scrollAnchorGeneration += 1
        let generation = scrollAnchorGeneration
        preservedScrollAnchor = anchor
        preservingScrollAnchor = true
        if let anchor {
            lastStableScrollID = anchor
        }
        // Move the column change and the top-left card together. Corrections below stay unanimated so a relayout cannot ease toward the top.
        withAnimation(LibraryMotion.density) {
            density = next
            scrolledID = anchor
        }
        Task { @MainActor in
            await Task.yield()
            guard generation == scrollAnchorGeneration else { return }
            restorePreservedScrollAnchor()
            try? await Task.sleep(for: .milliseconds(LibraryMotion.densitySettle))
            guard generation == scrollAnchorGeneration else { return }
            restorePreservedScrollAnchor()
            try? await Task.sleep(for: .milliseconds(80))
            guard generation == scrollAnchorGeneration else { return }
            preservingScrollAnchor = false
            preservedScrollAnchor = nil
            pinScrollIDToLeadingColumn()
            warmNearbyThumbnails()
        }
    }

    private func restoreOrPinScrollAnchor() {
        if preservingScrollAnchor {
            restorePreservedScrollAnchor()
        } else {
            pinScrollIDToLeadingColumn()
        }
    }

    private func restorePreservedScrollAnchor() {
        guard let preservedScrollAnchor, scrolledID != preservedScrollAnchor else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scrolledID = preservedScrollAnchor
        }
    }

    /// Multi-column `scrollPosition` must target a leading-column card; a right-column ID shifts the grid off the left edge.
    private func pinScrollIDToLeadingColumn() {
        let pinned = leadingColumnID(near: scrolledID, columns: density.columnCount)
        guard let pinned, scrolledID != pinned else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scrolledID = pinned
        }
    }

    /// Leading card of the row that contains `id` at `columns`. A missing id stays unset so a transient clear cannot jump to the top.
    private func leadingColumnID(near id: UUID?, columns: Int) -> UUID? {
        let entries = visibleEntries
        guard !entries.isEmpty, let id else { return nil }
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return entries[0].id
        }
        let columns = max(columns, 1)
        guard columns > 1 else { return entries[index].id }
        return entries[index - (index % columns)].id
    }

    /// Decodes the cards about to enter the two-column grid so the shrink does not stall on disk.
    private func warmNearbyThumbnails() {
        let entries = visibleEntries
        guard !entries.isEmpty else { return }
        let anchorID = (preservingScrollAnchor ? preservedScrollAnchor : nil) ?? scrolledID ?? lastStableScrollID
        let start = entries.firstIndex { $0.id == (anchorID ?? entries.first?.id) } ?? 0
        let lookahead = density == .single ? 10 : 16
        let end = min(entries.count, start + lookahead)
        let urls = entries[start..<end].compactMap(\.thumbnailURL)
        ThumbnailCache.warm(urls)
    }

    @ViewBuilder
    private func thumbnail(_ entry: LibraryEntry) -> some View {
        let image = entry.thumbnailURL.flatMap { ThumbnailCache.image(at: $0) }
        thumbnailFrame(image)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .allowsHitTesting(false)
                } else {
                    ZStack {
                        Rectangle().fill(DesignTokens.Color.separator)
                        Image(systemName: entry.isRecording ? "video" : "photo")
                            .foregroundStyle(DesignTokens.Color.textSecondary)
                    }
                }
            }
            .clipped()
            .clipShape(thumbnailShape)
            .contentShape(thumbnailShape)
    }

    private var thumbnailShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
    }

    /// One-up cards follow the image aspect ratio. Denser layouts stay square.
    private func thumbnailFrame(_ image: UIImage?) -> some View {
        let ratio: CGFloat = {
            guard density == .single,
                  let image,
                  image.size.width > 0,
                  image.size.height > 0
            else { return 1 }
            return image.size.width / image.size.height
        }()
        return Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: .infinity)
    }


    private var annotateBinding: Binding<LibraryEntry?> {
        Binding(
            get: { annotateID.flatMap { library.entry(id: $0) } },
            set: { annotateID = $0?.id }
        )
    }

    private var renamePresented: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }

    private var tagPresented: Binding<Bool> {
        Binding(get: { tagTarget != nil }, set: { if !$0 { tagTarget = nil } })
    }

    private var projectRenamePresented: Binding<Bool> {
        Binding(get: { renameProjectFrom != nil }, set: { if !$0 { renameProjectFrom = nil } })
    }
}

private struct NewProjectDrawer: View {
    @Binding var name: String
    var onCancel: () -> Void
    var onAdd: () -> Void
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            Text("New project")
                .font(DesignTokens.Typography.title)
                .foregroundStyle(DesignTokens.Color.textPrimary)

            TextField("Project", text: $name)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .focused($fieldFocused)
                .submitLabel(.done)
                .onSubmit(submit)
                .padding(.horizontal, DesignTokens.Spacing.md)
                .frame(height: 48)
                .background(DesignTokens.Color.field)

            HStack(spacing: DesignTokens.Spacing.sm) {
                Button("Cancel", action: onCancel)
                    .buttonStyle(GrabbitButtonStyle(fillsWidth: true))
                Button("Add", action: submit)
                    .buttonStyle(GrabbitButtonStyle(prominent: true, fillsWidth: true))
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.top, DesignTokens.Spacing.xl)
        .padding(.bottom, DesignTokens.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DesignTokens.Color.surface.ignoresSafeArea(edges: .bottom))
        .onAppear { fieldFocused = true }
    }

    private func submit() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        onAdd()
    }

}

private struct OrganizeSession: Identifiable {
    let id = UUID()
    let entryIDs: [UUID]
}

private struct PickedMediaFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .image) { media in
            SentTransferredFile(media.url)
        } importing: { received in
            PickedMediaFile(url: try Self.copy(received.file, fallbackExtension: "png"))
        }
        FileRepresentation(contentType: .movie) { media in
            SentTransferredFile(media.url)
        } importing: { received in
            PickedMediaFile(url: try Self.copy(received.file, fallbackExtension: "mov"))
        }
    }

    private static func copy(_ source: URL, fallbackExtension: String) throws -> URL {
        let ext = source.pathExtension.isEmpty ? fallbackExtension : source.pathExtension
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }
}

/// Fades every card except the current one-up card as the grid opens to two columns.
private struct PairCompanionFade: ViewModifier {
    var fades: Bool
    var opacity: Double
    var suppressLayout: Bool
    var density: LibraryDensity

    func body(content: Content) -> some View {
        content
            .opacity(fades ? opacity : 1)
            .scaleEffect(fades ? 0.94 + 0.06 * opacity : 1, anchor: .center)
            .animation(suppressLayout ? nil : LibraryMotion.density, value: density)
    }
}

private enum LibraryMotion {
    /// Short, critically damped spring so the column change starts immediately and settles cleanly.
    static let density = Animation.spring(response: 0.28, dampingFraction: 0.9)
    /// Companions fade in with the shrink instead of trailing it.
    static let companionReveal = Animation.easeOut(duration: 0.2)
    static let companionHold: UInt64 = 340
    /// Long enough for the density spring to finish before releasing the scroll anchor.
    static let densitySettle: UInt64 = 520
}

private enum ThumbnailCache {
    nonisolated(unsafe) private static let images: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 80
        return cache
    }()
    nonisolated private static let queue = DispatchQueue(label: "grabbit.thumbnail-cache", qos: .userInitiated)

    nonisolated static func image(at url: URL) -> UIImage? {
        let key = url as NSURL
        if let cached = images.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        images.setObject(image, forKey: key)
        return image
    }

    nonisolated static func warm(_ urls: [URL]) {
        let missing = urls.filter { images.object(forKey: $0 as NSURL) == nil }
        guard !missing.isEmpty else { return }
        queue.async {
            for url in missing {
                let key = url as NSURL
                if images.object(forKey: key) != nil { continue }
                if let image = UIImage(contentsOfFile: url.path)?.preparingForDisplay() {
                    images.setObject(image, forKey: key)
                }
            }
        }
    }
}

private enum LibraryDensity: Equatable {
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
        if scale > 1.12 {
            switch self {
            case .triple: return .pair
            case .pair: return .single
            case .single: return nil
            }
        }
        if scale < 0.88 {
            switch self {
            case .single: return .pair
            case .pair: return .triple
            case .triple: return nil
            }
        }
        return nil
    }
}
