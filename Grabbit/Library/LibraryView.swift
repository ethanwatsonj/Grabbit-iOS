//
//  LibraryView.swift
//  Grabbit
//

import PhotosUI
import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var experiments: ExperimentSettings
    @State private var projectFilter: String?
    /// Projects layout nest. `nil` at the root; empty string is "No project".
    @State private var openedProjectID: String?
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
    @State private var deleteProjectName: String?
    @State private var density: LibraryDensity = .pair
    @State private var scrollPosition = ScrollPosition(idType: UUID.self)
    /// Written on every scroll frame, so it is a plain reference that never invalidates the view.
    @State private var tracker = LibraryScrollTracker()
    /// Non-nil from the column change until the spring back to identity starts.
    @State private var zoom: LibraryZoomTransform?
    @State private var zoomFocusID: UUID?
    /// Focus card's new slot in the scroll view's frame. Kept after `zoom` clears so the spring has a fixed pivot.
    @State private var zoomPivot: CGPoint = .zero
    @State private var zoomAnimating = false
    /// True only while springing back, so the column change itself is never animated.
    @State private var zoomSettling = false
    /// Set after this pinch changes density. Another step needs a new pinch.
    @State private var pinchLocked = false
    /// Rubber band when pinching past 1-up or 3-up.
    @State private var edgeStretch: CGFloat = 1
    @State private var showNewProject = false
    @State private var newProjectText = ""
    @State private var showMediaPicker = false
    @State private var mediaItems: [PhotosPickerItem] = []
    @State private var bottomSafeInset: CGFloat = 0
    @EnvironmentObject private var dailyQueue: DailyQueueStore
    @State private var showDailyQueue = false

    private var isProjectsLayout: Bool {
        experiments.libraryLayout == .projects
    }

    private var isProjectsRoot: Bool {
        isProjectsLayout && openedProjectID == nil
    }

    private var projectBuckets: [LibraryProjectBucket] {
        LibraryProjectBucket.buckets(from: library)
    }

    private var visibleEntries: [LibraryEntry] {
        if isProjectsLayout {
            guard let openedProjectID else { return [] }
            if openedProjectID.isEmpty {
                return library.entries(in: nil).filter { $0.projectTag == nil }
            }
            return library.entries(in: openedProjectID)
        }
        return library.entries(in: projectFilter)
    }

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: LibraryGridMetrics.spacing, alignment: .top),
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
            if showsProjectChips {
                projectChips
            }
            if libraryContentIsEmpty {
                libraryEmptyState
            } else {
                libraryScrollBehavior(
                    ScrollView(.vertical) {
                        captureContent
                    }
                )
            }
        }
    }

    private var libraryTopBar: some View {
        GrabbitTopBar(title: navigationTitle) {
            if isProjectsLayout, openedProjectID != nil {
                Button {
                    closeOpenedProject()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back")
            } else {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Settings")
            }
        } trailing: {
            if isProjectsRoot {
                Color.clear.frame(width: 44, height: 44)
            } else {
                Button(isSelecting ? "Cancel" : "Select", action: toggleSelecting)
                    .font(DesignTokens.Typography.font(size: 15, weight: .regular))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .padding(.trailing, DesignTokens.Spacing.md)
                    .frame(minHeight: 44)
                    .opacity(visibleEntries.isEmpty && !isSelecting ? 0.4 : 1)
                    .disabled(visibleEntries.isEmpty && !isSelecting)
            }
        }
    }

    private var glassHeader: some View {
        VStack(spacing: 0) {
            libraryTopBar
            if showsProjectChips {
                projectChips
            }
        }
        // Full-width so Projects (no chips) still gets the same frost band as Grid/List.
        .frame(maxWidth: .infinity)
        .background {
            Rectangle()
                .fill(.thinMaterial)
                .overlay(DesignTokens.Color.background.opacity(0.62))
                .ignoresSafeArea(edges: .top)
        }
    }

    /// Grid, empty state, and daily tidy panel, so they can move under the frosted header.
    private var glassCaptureBase: some View {
        libraryScrollBehavior(
            ScrollView(.vertical) {
                if libraryContentIsEmpty {
                    libraryEmptyState
                        .containerRelativeFrame(.vertical)
                } else {
                    captureContent
                }
            }
        )
    }

    private var showsProjectChips: Bool {
        !isProjectsLayout
    }

    private var libraryContentIsEmpty: Bool {
        if isProjectsRoot { return projectBuckets.isEmpty }
        return visibleEntries.isEmpty
    }

    @ViewBuilder
    private var libraryEmptyState: some View {
        if isProjectsRoot {
            ContentUnavailableView(
                "No projects",
                systemImage: "folder",
                description: Text("Add a project or tidy captures into one to browse them here.")
            )
        } else {
            ContentUnavailableView(
                "No captures",
                systemImage: "photo.on.rectangle.angled",
                description: Text("Screenshots and recordings from the share sheet, screen recording, an attached folder, or the Photos Screenshots album show up here.")
            )
        }
    }

    /// Scroll position, pinch, and visibility tracking shared by both header styles.
    private func libraryScrollBehavior(_ scroll: some View) -> some View {
        scroll
            // Horizontal only. A top contentMargin adds on top of the safe-area inset (glass header
            // or a post-zoom safe-area change), which grows into a large gap under the chips.
            .contentMargins(.horizontal, LibraryGridMetrics.margin, for: .scrollContent)
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: LibraryScrollTracker.Viewport.self) { geometry in
                LibraryScrollTracker.Viewport(
                    width: geometry.containerSize.width,
                    height: geometry.containerSize.height,
                    origin: CGPoint(x: geometry.contentInsets.leading, y: geometry.contentInsets.top)
                )
            } action: { _, viewport in
                tracker.viewport = viewport
            }
            .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.5) { ids in
                tracker.visibleIDs = Set(ids)
                warmNearbyThumbnails()
            }
            .transaction(value: isSelecting) { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            .libraryZoom(zoom, pivot: zoomPivot, animation: zoomSpring)
            .scaleEffect(edgeStretch, anchor: .top)
            .simultaneousGesture(pinchToChangeDensity)
            // The scroll view is proposed the home-indicator inset as extra height, then this negative
            // padding reports the original size so the header and overlays stay put. The clip inside
            // `libraryZoom` is on the taller scroll, so a mid-list row runs off the screen edge.
            .padding(.bottom, -bottomSafeInset)
            .onChange(of: experiments.libraryLayout) { _, layout in
                zoom = nil
                zoomFocusID = nil
                edgeStretch = 1
                pinchLocked = layout != .grid
                if layout != .projects {
                    openedProjectID = nil
                }
                if isSelecting {
                    isSelecting = false
                    selectedIDs.removeAll()
                }
            }
            .onChange(of: projectFilter) { _, _ in
                zoom = nil
                zoomFocusID = nil
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    scrollPosition.scrollTo(edge: .top)
                }
                warmNearbyThumbnails()
            }
            .onAppear(perform: warmNearbyThumbnails)
            .sensoryFeedback(.selection, trigger: density)
    }

    @ViewBuilder
    private var captureContent: some View {
        switch experiments.libraryLayout {
        case .list:
            captureRows
        case .projects:
            if isProjectsRoot {
                projectCards
            } else {
                captureGrid
            }
        case .grid:
            captureGrid
        }
    }

    private var projectCards: some View {
        LazyVStack(spacing: DesignTokens.Spacing.xl) {
            ForEach(projectBuckets) { bucket in
                LibraryProjectCard(bucket: bucket) {
                    openProject(bucket)
                }
                .contextMenu {
                    if !bucket.isUnfiled {
                        Button("Rename project") {
                            renameProjectFrom = bucket.title
                            renameProjectText = bucket.title
                        }
                        Button("Delete project", role: .destructive) {
                            requestDeleteProject(bucket.title)
                        }
                    }
                }
            }
        }
        .padding(.top, LibraryGridMetrics.spacing)
        .padding(.bottom, libraryBottomContentInset)
        .onAppear {
            let urls = projectBuckets.flatMap(\.previews).compactMap(\.thumbnailURL)
            ThumbnailCache.warm(urls)
        }
    }

    private func openProject(_ bucket: LibraryProjectBucket) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            openedProjectID = bucket.id
            scrollPosition.scrollTo(edge: .top)
        }
        warmNearbyThumbnails()
    }

    private func closeOpenedProject() {
        if isSelecting {
            isSelecting = false
            selectedIDs.removeAll()
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            openedProjectID = nil
            scrollPosition.scrollTo(edge: .top)
        }
    }

    private var captureRows: some View {
        LazyVStack(spacing: 0) {
            ForEach(visibleEntries) { entry in
                captureListRow(entry)
                    .id(entry.id)
                    .onAppear { tracker.cardAppeared(entry.id) }
                    .onDisappear { tracker.cardDisappeared(entry.id) }
            }
        }
        .scrollTargetLayout()
        .padding(.bottom, libraryBottomContentInset)
    }

    private func captureListRow(_ entry: LibraryEntry) -> some View {
        let selected = isSelecting && selectedIDs.contains(entry.id)
        let project = entry.projectTag?.name
        return HStack(spacing: DesignTokens.Spacing.md) {
            listThumbnail(entry)
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                        .fill(.white.opacity(selected ? 0.28 : 0))
                        .allowsHitTesting(false)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(project ?? "No project")
                    .font(DesignTokens.Typography.font(size: 15, weight: .semibold))
                    .foregroundStyle(project == nil ? DesignTokens.Color.textSecondary : DesignTokens.Color.textPrimary)
                    .lineLimit(1)
                Text(entry.displayName)
                    .font(DesignTokens.Typography.font(size: 13, weight: .regular))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            if isSelecting {
                selectionBadge
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(!selected)
            } else {
                Button {
                    organizeSession = OrganizeSession(entryIDs: [entry.id])
                } label: {
                    Text("Tidy")
                        .font(DesignTokens.Typography.font(size: 13, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .padding(.horizontal, DesignTokens.Spacing.md)
                        .frame(minHeight: 32)
                        .background(
                            DesignTokens.Color.surface,
                            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                                .strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tidy")

                Button {
                    annotateID = entry.id
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Annotate")
            }
        }
        .padding(.vertical, DesignTokens.Spacing.sm)
        .frame(minHeight: 72)
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelecting {
                toggleSelection(entry.id)
            }
        }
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
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DesignTokens.Color.separator)
                .frame(height: 1)
        }
    }

    private func listThumbnail(_ entry: LibraryEntry) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
        let image = entry.thumbnailURL.flatMap { ThumbnailCache.image(at: $0) }
        return ZStack {
            shape.fill(DesignTokens.Color.separator)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFill()
            } else {
                Image(systemName: entry.isRecording ? "video" : "photo")
                    .foregroundStyle(DesignTokens.Color.textSecondary)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(shape)
        .contentShape(shape)
        .accessibilityHidden(true)
    }

    private var captureGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: LibraryGridMetrics.spacing) {
            ForEach(visibleEntries) { entry in
                captureCard(entry)
                    .geometryGroup()
                    .libraryZoomCompanion(zoom, isFocus: entry.id == zoomFocusID, animation: zoomSpring)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .scrollView)
                    } action: { frame in
                        recordFrame(frame, for: entry.id)
                    }
                    .onAppear { tracker.cardAppeared(entry.id) }
                    .onDisappear { tracker.cardDisappeared(entry.id) }
                    // Cells the lazy grid drops during the spring would otherwise fade out at their old slots.
                    .transition(.identity)
            }
        }
        .scrollTargetLayout()
        // A fresh grid per density: cached cells from the old column count otherwise linger at stale slots mid-zoom.
        .id(density)
        // Top padding (not contentMargins) so spacing under the chips stays a single regular gap after zoom.
        .padding(.top, LibraryGridMetrics.spacing)
        .padding(.bottom, LibraryGridMetrics.spacing)
        // Reserve space with padding (not safeAreaInset) so select / organize bar never resizes the scroll view.
        .padding(.bottom, libraryBottomContentInset)
    }

    /// Height of the select bar. It sits above the home indicator and does not fill that inset.
    private var organizeBarHeight: CGFloat {
        44 + DesignTokens.Spacing.xs * 2
    }

    /// Extra scroll padding so the last row can clear the select bar or daily-queue chip.
    /// The scroll view already draws through the home indicator. Only the daily-queue chip covers that inset.
    private var libraryBottomContentInset: CGFloat {
        if isSelecting, !selectedIDs.isEmpty { return organizeBarHeight }
        if showsDailyQueueButton { return 72 + bottomSafeInset }
        return 0
    }

    private var libraryChrome: some View {
        Group {
            if experiments.libraryHeaderStyle == .glass {
                // safeAreaBar matches system glass bars (scroll edge effect) for Grid, List,
                // Projects root, and nested project — not only the taller chips header.
                glassCaptureBase
                    .safeAreaBar(edge: .top, spacing: 0) {
                        glassHeader
                    }
            } else {
                VStack(spacing: 0) {
                    libraryTopBar
                    captureList
                }
            }
        }
            .background(DesignTokens.Color.background.ignoresSafeArea(edges: [.top, .bottom]))
            .toolbar(.hidden, for: .navigationBar)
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
            .overlay(alignment: .bottom) {
                if showsDailyQueueButton {
                    dailyQueueButton
                        .padding(.bottom, DesignTokens.Spacing.lg)
                        .offset(y: bottomSafeInset)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                if isSelecting, !selectedIDs.isEmpty {
                    organizeBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: isSelecting)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: showsDailyQueueButton)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: selectedIDs.isEmpty)
            .photosPicker(
                isPresented: $showMediaPicker,
                selection: $mediaItems,
                matching: .any(of: [.images, .videos])
            )
            .onChange(of: mediaItems) { _, items in
                importPickedItems(items)
            }
            .overlay { dailyQueueScrim }
            .overlay(alignment: .bottom) { dailyQueueDrawer }
            .animation(.spring(response: 0.34, dampingFraction: 0.9), value: showDailyQueue)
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
            .confirmationDialog(
                deleteProjectDialogTitle,
                isPresented: deleteProjectPresented,
                titleVisibility: .visible
            ) {
                Button("Delete contents", role: .destructive) {
                    confirmDeleteProject(deleteContents: true)
                }
                Button("Move contents to no project") {
                    confirmDeleteProject(deleteContents: false)
                }
                Button("Cancel", role: .cancel) {
                    deleteProjectName = nil
                }
            } message: {
                Text(deleteProjectDialogMessage)
            }
            .onChange(of: experiments.tidyMode) { _, mode in
                if mode != .dailyQueue { showDailyQueue = false }
            }
    }

    private var deleteProjectDialogTitle: String {
        guard let deleteProjectName else { return "Delete project?" }
        return "Delete “\(deleteProjectName)”?"
    }

    private var deleteProjectDialogMessage: String {
        guard let deleteProjectName else {
            return "Choose what happens to items in this project."
        }
        let count = library.entries(in: deleteProjectName).count
        let noun = count == 1 ? "item" : "items"
        return "This project has \(count) \(noun). Delete them, or move them to no project."
    }

    private var showsDailyQueueButton: Bool {
        guard experiments.tidyMode == .dailyQueue, !isSelecting, !showDailyQueue else { return false }
        if isProjectsLayout {
            guard isProjectsRoot else { return false }
        } else {
            guard projectFilter == nil else { return false }
        }
        return !dailyQueue.drafts.isEmpty || (dailyQueue.isAllSet && dailyQueue.hasMoreCandidates)
    }

    private var dailyQueueButton: some View {
        let glass = experiments.libraryHeaderStyle == .glass
        return Button {
            showDailyQueue = true
        } label: {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Image(systemName: dailyQueue.isAllSet ? "tray" : "tray.full")
                    .font(.system(size: 15, weight: .semibold))
                Text("Daily queue")
                Group {
                    if dailyQueue.isAllSet {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                    } else {
                        Text("\(dailyQueue.drafts.count)")
                            .font(DesignTokens.Typography.font(size: 13, weight: .semibold))
                    }
                }
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(DesignTokens.Color.field, in: Capsule())
            }
            .font(DesignTokens.Typography.button)
            .foregroundStyle(DesignTokens.Color.textPrimary)
            .padding(.leading, DesignTokens.Spacing.lg)
            .padding(.trailing, DesignTokens.Spacing.sm)
            .frame(minHeight: 48)
            .background {
                if glass {
                    Capsule().fill(.ultraThinMaterial)
                } else {
                    Capsule().fill(DesignTokens.Color.surface)
                }
            }
            .overlay {
                Capsule().strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
            }
            .shadow(color: .black.opacity(glass ? 0.12 : 0.08), radius: glass ? 10 : 6, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dailyQueue.isAllSet ? "Daily queue, all set" : "Daily queue, \(dailyQueue.drafts.count) captures")
    }

    @ViewBuilder
    private var dailyQueueScrim: some View {
        if showDailyQueue {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { showDailyQueue = false }
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var dailyQueueDrawer: some View {
        if showDailyQueue {
            DailyQueueDrawer {
                showDailyQueue = false
            }
            .transition(.move(edge: .bottom))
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
            if isProjectsLayout {
                openedProjectID = name
            } else {
                projectFilter = name
            }
        }
        dismissNewProject()
    }

    private func importPickedItems(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let project: String? = {
            if isProjectsLayout {
                guard let openedProjectID, !openedProjectID.isEmpty else { return nil }
                return openedProjectID
            }
            return projectFilter
        }()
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
        guard let renameProjectFrom else { return }
        let previous = renameProjectFrom
        guard library.renameProject(from: previous, to: renameProjectText) else { return }
        let next = CaptureTag.normalizeName(
            OrganizeLabels.sanitizedProjectName(renameProjectText) ?? renameProjectText
        )
        guard !next.isEmpty else { return }
        if openedProjectID?.caseInsensitiveCompare(previous) == .orderedSame {
            openedProjectID = next
        }
        if projectFilter?.caseInsensitiveCompare(previous) == .orderedSame {
            projectFilter = next
        }
    }

    private func requestDeleteProject(_ name: String) {
        let count = library.entries(in: name).count
        if count == 0 {
            applyDeleteProject(named: name, deleteContents: true)
            return
        }
        deleteProjectName = name
    }

    private func confirmDeleteProject(deleteContents: Bool) {
        guard let name = deleteProjectName else { return }
        applyDeleteProject(named: name, deleteContents: deleteContents)
        deleteProjectName = nil
    }

    private func applyDeleteProject(named name: String, deleteContents: Bool) {
        guard library.deleteProject(named: name, deleteContents: deleteContents) else { return }
        if projectFilter?.caseInsensitiveCompare(name) == .orderedSame {
            projectFilter = nil
        }
        if openedProjectID?.caseInsensitiveCompare(name) == .orderedSame {
            openedProjectID = nil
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
            GrabbitAddButtonLabel(glass: experiments.libraryHeaderStyle == .glass)
        }
        .buttonStyle(.plain)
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
                            Button("Delete project", role: .destructive) {
                                requestDeleteProject(name)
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
        MagnifyGesture()
            .onChanged { value in
                guard experiments.libraryLayout == .grid, !pinchLocked else { return }
                let ratio = value.magnification
                if let next = density.stepped(byMagnification: ratio) {
                    guard !zoomAnimating else { return }
                    pinchLocked = true
                    edgeStretch = 1
                    step(to: next)
                } else if !zoomAnimating {
                    edgeStretch = LibraryDensity.edgeStretch(density, ratio: ratio)
                }
            }
            .onEnded { _ in
                pinchLocked = false
                if edgeStretch != 1 {
                    withAnimation(LibraryMotion.edge) {
                        edgeStretch = 1
                    }
                }
            }
    }

    /// The focus card's row lands at the top, then the grid springs from the focus card's old frame to its new slot.
    private func step(to next: LibraryDensity) {
        let entries = visibleEntries
        let focus = focusCard(in: entries)
        let columns = next.columnCount
        // No animation, but transitions that carry their own (captions) still fade.
        let commit = Transaction(animation: nil)

        guard let focus,
              let oldFrame = tracker.onScreenFrame(entries[focus].id),
              tracker.viewport.width > 0
        else {
            withTransaction(commit) { density = next }
            return
        }

        let rowStart = focus - focus % columns
        // First row keeps the grid's top padding; mid-list rows pin flush to the visible top.
        let topPadding = rowStart == 0 ? LibraryGridMetrics.spacing : 0
        let newFrame = LibraryGridMetrics.slotFrame(
            index: focus,
            columns: columns,
            viewport: tracker.viewport,
            topPadding: topPadding
        )
        tracker.pendingFocusID = entries[focus].id
        tracker.zoomAnchorID = entries[focus].id
        tracker.predictedFocusFrame = newFrame
        zoomAnimating = true
        let start = LibraryZoomTransform(
            from: tracker.viewport.frameRect(oldFrame),
            to: tracker.viewport.frameRect(newFrame)
        )
        withTransaction(commit) {
            density = next
            zoomFocusID = entries[focus].id
            zoom = start
            zoomPivot = start.destination.origin
            if rowStart == 0 {
                // Edge scroll keeps the normal top gap; id+.top would scroll the padding away.
                scrollPosition.scrollTo(edge: .top)
            } else {
                scrollPosition.scrollTo(id: entries[rowStart].id, anchor: .top)
            }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(LibraryMotion.settleFallback))
            settleFromMeasuredSlot()
        }
    }

    /// Springs the grid back to identity. The start transform must already be laid out, or the spring has nothing to animate from.
    private func settleZoom() {
        guard tracker.pendingFocusID != nil else { return }
        tracker.pendingFocusID = nil
        tracker.predictedFocusFrame = nil
        zoomSettling = true
        zoom = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(LibraryMotion.zoomDuration))
            zoomSettling = false
            zoomAnimating = false
            zoomFocusID = nil
            repairTopSpacingIfNeeded()
            warmNearbyThumbnails()
        }
    }

    /// If a column change left the first cards pushed down, snap back to the real top.
    private func repairTopSpacingIfNeeded() {
        let entries = visibleEntries
        guard let first = entries.first, let frame = tracker.frames[first.id] else { return }
        // Only repair when the list start is on screen but sitting well below the normal top padding.
        guard frame.minY > LibraryGridMetrics.spacing + 8 else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scrollPosition.scrollTo(edge: .top)
        }
    }

    private var zoomSpring: Animation? {
        zoomSettling ? LibraryMotion.zoom : nil
    }

    /// Top-left card that is at least half on screen.
    /// Back-to-back steps keep the previous focus while it is still in the top row, so snapping to row starts does not drift.
    private func focusCard(in entries: [LibraryEntry]) -> Int? {
        guard let top = entries.firstIndex(where: { tracker.onScreenFrame($0.id) != nil }) else { return nil }
        let rowEnd = top - top % density.columnCount + density.columnCount
        if let anchor = tracker.zoomAnchorID,
           let index = entries.firstIndex(where: { $0.id == anchor }),
           index >= top, index < rowEnd,
           tracker.onScreenFrame(anchor) != nil {
            return index
        }
        return top
    }

    /// The focus card reaching its predicted slot starts the spring.
    /// Passes before the scroll lands report other positions, so those are ignored.
    private func recordFrame(_ frame: CGRect, for id: UUID) {
        guard frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.width > 0 else { return }
        tracker.frames[id] = frame
        guard id == tracker.pendingFocusID, let predicted = tracker.predictedFocusFrame else { return }
        if LibraryGridMetrics.sameSlot(frame, predicted) {
            settleZoom()
        }
    }

    /// Near the end of the list the scroll is clamped, so the focus card never reaches the predicted slot.
    /// Retarget to where it did land, then spring one runloop later so the corrected start is laid out first.
    private func settleFromMeasuredSlot() {
        guard let id = tracker.pendingFocusID, let zoom else { return }
        guard let predicted = tracker.predictedFocusFrame,
              let landed = tracker.frames[id],
              abs(landed.width - predicted.width) < 1,
              !LibraryGridMetrics.sameSlot(landed, predicted)
        else {
            settleZoom()
            return
        }
        let retargeted = zoom.retargeted(to: tracker.viewport.frameRect(landed))
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            self.zoom = retargeted
            zoomPivot = retargeted.destination.origin
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1))
            settleZoom()
        }
    }

    private var navigationTitle: String {
        if isSelecting { return "Select media" }
        if isProjectsLayout {
            if let openedProjectID {
                return openedProjectID.isEmpty ? "No project" : openedProjectID
            }
            return "Projects"
        }
        return projectFilter ?? "Grabbit"
    }

    private var selectedFileURLs: [URL] {
        visibleEntries
            .filter { selectedIDs.contains($0.id) }
            .map(\.fileURL)
    }

    private var organizeBarFill: AnyShapeStyle {
        if experiments.libraryHeaderStyle == .glass {
            AnyShapeStyle(.ultraThinMaterial)
        } else {
            AnyShapeStyle(DesignTokens.Color.background)
        }
    }

    private var organizeBar: some View {
        ZStack {
            Text("\(selectedIDs.count) selected")
                .font(DesignTokens.Typography.font(size: 16, weight: .regular))
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .center)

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
        .padding(.vertical, DesignTokens.Spacing.xs)
        .background(organizeBarFill)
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
                    if experiments.tidyMode == .manual {
                        Button("Tidy") { organizeSession = OrganizeSession(entryIDs: [entry.id]) }
                    }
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
            let selected = isSelecting && selectedIDs.contains(entry.id)
            VStack(alignment: .leading, spacing: density.showsCaption ? 6 : 0) {
                thumbnail(entry)
                    .overlay {
                        thumbnailShape
                            .fill(.white.opacity(selected ? 0.28 : 0))
                            .allowsHitTesting(false)
                    }
                    .animation(.easeOut(duration: 0.16), value: selected)
                if density.showsCaption {
                    Text(entry.displayName)
                        .font(DesignTokens.Typography.font(size: 13, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity.animation(LibraryMotion.caption))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if selected {
                    selectionBadge
                        .padding(6)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var selectionBadge: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 22, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(DesignTokens.Color.textOnPrimary, DesignTokens.Color.primary)
            .accessibilityLabel("Selected")
    }

    /// Decodes the cards about to enter a denser grid so the zoom does not stall on disk.
    private func warmNearbyThumbnails() {
        let entries = visibleEntries
        guard !entries.isEmpty else { return }
        let start = entries.firstIndex { tracker.visibleIDs.contains($0.id) } ?? 0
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

    private var deleteProjectPresented: Binding<Bool> {
        Binding(get: { deleteProjectName != nil }, set: { if !$0 { deleteProjectName = nil } })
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

private enum LibraryMotion {
    /// No bounce, so the focus card lands in its slot without overshooting a neighbor.
    static let zoom = Animation.snappy(duration: 0.3)
    /// Spring length plus its settle tail, before the next step can start.
    static let zoomDuration = 340
    static let edge = Animation.snappy(duration: 0.25)
    static let caption = Animation.easeOut(duration: 0.18)
    /// Starts the spring if the focus card never reports a new frame.
    static let settleFallback = 60
}

