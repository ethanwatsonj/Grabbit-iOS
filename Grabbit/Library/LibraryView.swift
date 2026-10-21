//
//  LibraryView.swift
//  Grabbit
//

import PhotosUI
import SwiftUI
import UIKit

/// Library root. A project push exists only while Library layout is Projects.
struct LibraryView: View {
    @State private var projectPath: [String] = []

    var body: some View {
        NavigationStack(path: $projectPath) {
            LibraryScreen(projectPath: $projectPath)
                .navigationDestination(for: String.self) { projectID in
                    LibraryScreen(fixedProjectID: projectID, projectPath: $projectPath)
                        .navigationBarBackButtonHidden(true)
                        .background {
                            ProjectPopGestureEnabler()
                                .allowsHitTesting(false)
                        }
                }
        }
    }
}

private struct LibraryScreen: View {
    /// Set on a pushed project. `nil` is the library root. Empty string is "No project".
    var fixedProjectID: String? = nil
    @Binding var projectPath: [String]
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var experiments: ExperimentSettings
    @State private var projectFilter: String?

    private var openedProjectID: String? { fixedProjectID }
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
    /// Non-nil from the column change until the flight finishes.
    @State private var flight: LibraryCardFlight?
    @State private var zoomFocusID: UUID?
    @State private var zoomAnimating = false
    /// Invalidates a step's timeout once a newer step, or the end of this one, has taken over.
    @State private var zoomGeneration = UUID()
    /// Set after this pinch changes density. Another step needs a new pinch.
    @State private var pinchLocked = false
    /// Live scale while the fingers move, before a step commits. 1 at rest.
    @State private var fingerScale: CGFloat = 1
    /// Captions hide for the flight and fade back in after landing.
    @State private var captionsRevealed = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showNewProject = false
    @State private var newProjectText = ""
    @State private var showAddMenu = false
    @State private var showMediaPicker = false
    @State private var mediaItems: [PhotosPickerItem] = []
    @State private var bottomSafeInset: CGFloat = 0
    @EnvironmentObject private var dailyQueue: DailyQueueStore
    @Environment(\.colorScheme) private var colorScheme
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
        libraryWithSheets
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
        // Scheme-locked ink so safeAreaBar / materials cannot flip label colors from
        // captures scrolling underneath — only the app light/dark appearance.
        let primary = DesignTokens.Color.textPrimary(colorScheme)
        let secondary = DesignTokens.Color.textSecondary(colorScheme)
        return GrabbitTopBar(title: navigationTitle, titleColor: primary) {
            if isProjectsLayout, openedProjectID != nil {
                Button {
                    closeOpenedProject()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(primary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back")
            } else {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(primary)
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
                    .foregroundStyle(secondary)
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
            // Frost stays the light or dark header for the current mode. The material
            // must not follow the photos scrolling underneath.
            ZStack {
                Rectangle().fill(.thinMaterial)
                Rectangle().fill(DesignTokens.Color.background(colorScheme).opacity(0.88))
            }
            .ignoresSafeArea(edges: .top)
        }
        .environment(\.colorScheme, colorScheme)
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
            // Horizontal only. A top contentMargin adds on top of the safe-area bar (glass header
            // or a post-zoom safe-area change), which grows into a large gap under the chips.
            .contentMargins(.horizontal, LibraryGridMetrics.margin, for: .scrollContent)
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: LibraryScrollTracker.Viewport.self) { geometry in
                LibraryScrollTracker.Viewport(
                    width: geometry.containerSize.width,
                    height: geometry.containerSize.height,
                    origin: CGPoint(x: geometry.contentInsets.leading, y: geometry.contentInsets.top),
                    contentOffsetY: geometry.contentOffset.y,
                    contentHeight: geometry.contentSize.height
                )
            } action: { _, viewport in
                tracker.viewport = viewport
            }
            .transaction(value: isSelecting) { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            .scrollDisabled(zoomAnimating && tracker.flightStarted)
            .simultaneousGesture(pinchToChangeDensity)
            // The scroll view is proposed the home-indicator inset as extra height, then this negative
            // padding reports the original size so the header and overlays stay put.
            .padding(.bottom, -bottomSafeInset)
            .onChange(of: experiments.libraryLayout) { _, layout in
                cancelFlight()
                pinchLocked = layout != .grid
                if layout != .projects {
                    projectPath.removeAll()
                }
                if isSelecting {
                    isSelecting = false
                    selectedIDs.removeAll()
                }
            }
            .onChange(of: projectFilter) { _, _ in
                cancelFlight()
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
        guard isProjectsLayout, fixedProjectID == nil else { return }
        projectPath.append(bucket.id)
        warmNearbyThumbnails()
    }

    private func closeOpenedProject() {
        if isSelecting {
            isSelecting = false
            selectedIDs.removeAll()
        }
        dismiss()
    }

    private var captureRows: some View {
        LazyVStack(spacing: 0) {
            ForEach(visibleEntries) { entry in
                captureListRow(entry)
                    .id(entry.id)
                    .onScrollVisibilityChange(threshold: 0.5) { isVisible in
                        observeVisibility(isVisible, id: entry.id)
                    }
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
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .lineLimit(1)
                Text(entry.displayName)
                    .font(DesignTokens.Typography.font(size: 15, weight: .semibold))
                    .foregroundStyle(DesignTokens.Color.textPrimary)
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
            }
        }
        .padding(.vertical, DesignTokens.Spacing.sm)
        .frame(minHeight: 72)
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelecting {
                toggleSelection(entry.id)
            } else {
                annotateID = entry.id
            }
        }
        .accessibilityAddTraits(.isButton)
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
        let thumbURL = entry.thumbnailURL
        let image = thumbURL.flatMap { ThumbnailCache.image(at: $0) }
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
        .id(thumbURL.map { ThumbnailCache.generation(at: $0) } ?? 0)
        .accessibilityHidden(true)
    }

    private var captureGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: density.rowSpacing) {
            ForEach(visibleEntries) { entry in
                captureCard(entry)
                    .geometryGroup()
                    .libraryCardFlight(
                        outgoing: flight?.outgoing[entry.id],
                        progress: flight?.progress ?? 1,
                        lead: flight?.lead ?? fingerScale,
                        entering: flight != nil && flight?.outgoing[entry.id] == nil
                    )
                    .zIndex(zoomAnimating && entry.id == zoomFocusID ? 1 : 0)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .scrollView)
                    } action: { frame in
                        recordFrame(frame, for: entry.id)
                    }
                    .onScrollVisibilityChange(threshold: 0.5) { isVisible in
                        observeVisibility(isVisible, id: entry.id)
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
        // Reserve space with padding (not safeAreaInset) so the floating Tidy chip never resizes the scroll view.
        .padding(.bottom, libraryBottomContentInset)
    }

    /// Extra scroll padding so the last row can clear the floating Tidy chip or daily-queue chip.
    /// The scroll view already draws through the home indicator, and both chips cover that inset.
    private var libraryBottomContentInset: CGFloat {
        if isSelecting, !selectedIDs.isEmpty { return 88 + bottomSafeInset }
        if showsDailyQueueButton { return 80 + bottomSafeInset }
        return 0
    }

    private var libraryChrome: some View {
        Group {
            if experiments.libraryHeaderStyle == .glass {
                // safeAreaBar keeps the header over scrolling content for Grid, List,
                // Projects root, and nested project. The top edge effect is hidden so
                // the bar does not flip dark when a dark capture passes behind it.
                glassCaptureBase
                    .scrollEdgeEffectHidden(true, for: .top)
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
            showAddMenu = false
            isSelecting = true
        }
    }

    private var libraryWithOverlays: some View {
        libraryChrome
            // Root stays mounted under a pushed project. Only the top screen may own
            // the FAB / drawers — otherwise the buried root steals Add media (system
            // sheet) while New project draws underneath and never appears.
            .overlay {
                if isActiveLibraryScreen, showAddMenu {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { dismissAddMenu() }
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isActiveLibraryScreen, !isSelecting {
                    addButton
                        .padding(.trailing, DesignTokens.Spacing.xl)
                        .padding(.bottom, DesignTokens.Spacing.xl)
                        .offset(y: bottomSafeInset)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                if isActiveLibraryScreen, showsDailyQueueButton {
                    dailyQueueButton
                        .padding(.horizontal, DesignTokens.Spacing.xl)
                        .padding(.bottom, DesignTokens.Spacing.xl)
                        .offset(y: bottomSafeInset)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                if isActiveLibraryScreen, isSelecting, !selectedIDs.isEmpty {
                    selectionActions
                        .padding(.horizontal, DesignTokens.Spacing.xl)
                        .padding(.bottom, DesignTokens.Spacing.xxl)
                        .offset(y: bottomSafeInset)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: isSelecting)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: showsDailyQueueButton)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: selectedIDs.isEmpty)
            .photosPicker(
                isPresented: activeMediaPicker,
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
            .onChange(of: isActiveLibraryScreen) { _, active in
                guard !active else { return }
                showAddMenu = false
                showNewProject = false
                showMediaPicker = false
                showDailyQueue = false
            }
    }

    /// Photos picker must not present from a buried root under a pushed project.
    private var activeMediaPicker: Binding<Bool> {
        Binding(
            get: { isActiveLibraryScreen && showMediaPicker },
            set: { showMediaPicker = $0 }
        )
    }

    @ViewBuilder
    private var newProjectScrim: some View {
        if isActiveLibraryScreen, showNewProject {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture(perform: dismissNewProject)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var newProjectDrawer: some View {
        if isActiveLibraryScreen, showNewProject {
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
            .onChange(of: experiments.multiTidyMode) { _, mode in
                if mode != .tidySuggestions { showDailyQueue = false }
                syncNeedsTidyingScope()
            }
            .onAppear(perform: syncNeedsTidyingScope)
            .onChange(of: openedProjectID) { _, _ in syncNeedsTidyingScope() }
            .onChange(of: projectFilter) { _, _ in syncNeedsTidyingScope() }
            .onChange(of: projectPath) { _, _ in syncNeedsTidyingScope() }
            .onChange(of: experiments.libraryLayout) { _, _ in syncNeedsTidyingScope() }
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

    private var needsTidyingScope: NeedsTidyingScope {
        if isProjectsLayout {
            // Projects root: all captures that need tidying. Inside a bucket: that project only.
            guard let openedProjectID else { return .all }
            return .project(openedProjectID.isEmpty ? nil : openedProjectID)
        }
        if let projectFilter {
            return .project(projectFilter)
        }
        return .all
    }

    /// Root stays mounted under a pushed project; only the top screen owns the queue scope.
    private var isActiveLibraryScreen: Bool {
        if !isProjectsLayout { return true }
        if let openedProjectID {
            return projectPath.last == openedProjectID
        }
        return projectPath.isEmpty
    }

    private func syncNeedsTidyingScope() {
        guard isActiveLibraryScreen else { return }
        dailyQueue.scope = needsTidyingScope
    }

    private var showsDailyQueueButton: Bool {
        guard isActiveLibraryScreen else { return false }
        guard experiments.multiTidyMode == .tidySuggestions, !isSelecting, !showDailyQueue else { return false }
        return dailyQueue.candidateCount > 0
    }

    private var dailyQueueButton: some View {
        let glass = experiments.libraryHeaderStyle == .glass
        let count = dailyQueue.candidateCount
        return Button {
            showDailyQueue = true
        } label: {
            dailyQueueLabel(glass: glass, count: count)
        }
        .buttonStyle(.plain)
        // Claim the full capsule so taps don't fall through glass/padding onto grid cards.
        .contentShape(Capsule())
        .accessibilityLabel("To Tidy, \(count) captures")
    }

    @ViewBuilder
    private func dailyQueueLabel(glass: Bool, count: Int) -> some View {
        let face = HStack(spacing: DesignTokens.Spacing.sm) {
            Text("To Tidy")
            Text("\(count)")
                .font(DesignTokens.Typography.font(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textOnPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: true)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.28), in: Capsule())
        }
        .font(DesignTokens.Typography.button)
        .foregroundStyle(DesignTokens.Color.textOnPrimary)
        .padding(.leading, DesignTokens.Spacing.lg)
        .padding(.trailing, DesignTokens.Spacing.sm)
        .frame(minHeight: 48)
        .fixedSize(horizontal: true, vertical: false)
        .contentShape(Capsule())

        if glass {
            // Primary fill under the glass so frost samples sky, not the photo grid (avoids muddy grey).
            face
                .background(DesignTokens.Color.primary, in: Capsule())
                .glassEffect(.regular.tint(DesignTokens.Color.primary).interactive(), in: Capsule())
                .contentShape(Capsule())
        } else {
            face
                .background(DesignTokens.Color.primary, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                .contentShape(Capsule())
        }
    }

    @ViewBuilder
    private var dailyQueueScrim: some View {
        if isActiveLibraryScreen, showDailyQueue {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { showDailyQueue = false }
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var dailyQueueDrawer: some View {
        if isActiveLibraryScreen, showDailyQueue {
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
                // Assign a fresh path so NavigationStack remounts the destination
                // when creating a project from inside another one.
                if fixedProjectID != nil {
                    var next = projectPath
                    if next.isEmpty {
                        next = [name]
                    } else {
                        next[next.count - 1] = name
                    }
                    projectPath = next
                } else {
                    projectPath.append(name)
                }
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
        if let index = projectPath.firstIndex(where: { $0.caseInsensitiveCompare(previous) == .orderedSame }) {
            projectPath[index] = next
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
        projectPath.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    private var addButton: some View {
        let glass = experiments.libraryHeaderStyle == .glass
        return VStack(alignment: .trailing, spacing: DesignTokens.Spacing.xs) {
            if showAddMenu {
                addMenuDropdown
                    .transition(
                        .opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing))
                    )
            }

            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    showAddMenu.toggle()
                }
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(GrabbitAddButtonStyle(glass: glass))
            .buttonBorderShape(.circle)
            .contentShape(Circle())
            .accessibilityLabel("Add")
            .accessibilityValue(showAddMenu ? "Expanded" : "Collapsed")
        }
        .fixedSize()
        .contentShape(Rectangle())
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: showAddMenu)
    }

    private var addMenuDropdown: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            addMenuRow(title: "Add project", systemImage: "folder.badge.plus") {
                dismissAddMenu()
                newProjectText = ""
                showNewProject = true
            }
            Rectangle()
                .fill(DesignTokens.Color.separator)
                .frame(height: 1)
                .accessibilityHidden(true)
            addMenuRow(title: "Add media", systemImage: "photo.badge.plus") {
                dismissAddMenu()
                showMediaPicker = true
            }
        }
        .frame(width: 168)
        .background(DesignTokens.Color.surface, in: shape)
        .overlay {
            shape.strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
        }
        .contentShape(shape)
        .shadow(color: .black.opacity(0.08), radius: 12, y: -6)
    }

    private func addMenuRow(
        title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .frame(width: 22, alignment: .center)
                    .accessibilityHidden(true)
                Text(title)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func dismissAddMenu() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            showAddMenu = false
        }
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
                .fill(DesignTokens.Color.separator(colorScheme))
                .frame(height: 1)
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        let primary = DesignTokens.Color.textPrimary(colorScheme)
        let surface = DesignTokens.Color.surface(colorScheme)
        return Button(action: action) {
            Text(title)
                .font(DesignTokens.Typography.font(size: 13, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(primary)
                .background(
                    selected ? primary.opacity(0.08) : surface,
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
                    let lead = reduceMotion ? 1 : LibraryDensity.fingerScale(density, ratio: ratio)
                    step(to: next, lead: lead)
                } else if !zoomAnimating, !reduceMotion {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        fingerScale = LibraryDensity.fingerScale(density, ratio: ratio)
                    }
                }
            }
            .onEnded { _ in
                pinchLocked = false
                guard fingerScale != 1 else { return }
                withAnimation(LibraryMotion.edge) {
                    fingerScale = 1
                }
            }
    }

    /// Relayouts without animation, keeps the focus card's center, then flies every visible card into its new slot.
    private func step(to next: LibraryDensity, lead: CGFloat) {
        let entries = visibleEntries
        let focus = focusCard(in: entries)
        let commit = Transaction(animation: nil)

        guard let focus,
              let oldFrame = tracker.onScreenFrame(entries[focus].id),
              tracker.viewport.width > 0
        else {
            withTransaction(commit) {
                density = next
                fingerScale = 1
                captionsRevealed = next.showsCaption
            }
            return
        }

        let id = entries[focus].id
        let outgoing = tracker.frames
        let generation = UUID()
        tracker.zoomAnchorID = id
        tracker.holdFocusID = id
        tracker.holdCenterY = oldFrame.midY
        tracker.holdWidth = oldFrame.width
        tracker.holdContentHeight = tracker.viewport.contentHeight
        tracker.holdCorrected = false
        tracker.flightStarted = false
        zoomGeneration = generation
        zoomFocusID = id
        zoomAnimating = true
        withTransaction(commit) {
            density = next
            fingerScale = 1
            captionsRevealed = reduceMotion && next.showsCaption
            if reduceMotion {
                flight = nil
            } else {
                flight = LibraryCardFlight(outgoing: outgoing, lead: lead, progress: 0, focusID: id)
            }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(LibraryMotion.settleFallback))
            guard zoomGeneration == generation, !tracker.flightStarted else { return }
            if reduceMotion {
                endHold()
            } else {
                startFlight(generation: generation)
            }
        }
    }

    /// Nudges scroll, without animation, so the focus card's center stays put once its new frame exists.
    private func recordFrame(_ frame: CGRect, for id: UUID) {
        guard frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.width > 0 else { return }
        tracker.frames[id] = frame
        guard id == tracker.holdFocusID, !tracker.flightStarted else { return }
        if !tracker.holdCorrected {
            guard abs(frame.width - tracker.holdWidth) > 8 else { return }
            tracker.holdCorrected = true
            let delta = frame.midY - tracker.holdCenterY
            let minOffset = -tracker.viewport.origin.y
            let proposed = tracker.viewport.contentOffsetY + delta
            if abs(delta) <= 0.5 {
                commitHold()
                return
            }
            var target = max(proposed, minOffset)
            if abs(tracker.viewport.contentHeight - tracker.holdContentHeight) > 1 {
                let maxOffset = max(minOffset, tracker.viewport.contentHeight - tracker.viewport.height)
                target = min(target, maxOffset)
            }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                scrollPosition.scrollTo(y: target)
            }
            return
        }
        guard abs(frame.midY - tracker.holdCenterY) < 2 else { return }
        commitHold()
    }

    private func commitHold() {
        if reduceMotion {
            endHold()
        } else {
            startFlight(generation: zoomGeneration)
        }
    }

    private func startFlight(generation: UUID) {
        guard zoomGeneration == generation, !tracker.flightStarted, flight != nil else { return }
        tracker.flightStarted = true
        tracker.holdFocusID = nil
        withAnimation(LibraryMotion.zoom) {
            flight?.progress = 1
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(LibraryMotion.zoomDuration))
            guard zoomGeneration == generation else { return }
            endFlight()
        }
    }

    /// Drops the flight after the spring and fades captions back in when this density shows them.
    private func endFlight() {
        flight = nil
        zoomAnimating = false
        zoomFocusID = nil
        tracker.holdFocusID = nil
        if density.showsCaption {
            withAnimation(LibraryMotion.caption) {
                captionsRevealed = true
            }
        } else {
            captionsRevealed = false
        }
        warmNearbyThumbnails()
    }

    /// Column change with no flight. Used for Reduce Motion and when the new frame never arrives.
    private func endHold() {
        tracker.flightStarted = true
        tracker.holdFocusID = nil
        flight = nil
        zoomAnimating = false
        zoomFocusID = nil
        captionsRevealed = density.showsCaption
        warmNearbyThumbnails()
    }

    private func cancelFlight() {
        zoomGeneration = UUID()
        tracker.flightStarted = true
        tracker.holdFocusID = nil
        flight = nil
        zoomAnimating = false
        zoomFocusID = nil
        fingerScale = 1
        captionsRevealed = density.showsCaption
    }

    /// Finger scale at rest. During a flight, cards that are already on screen keep the pinch lead; cards fading in stay at 1.
    private func flightLead(for id: UUID) -> CGFloat {
        guard let flight else { return fingerScale }
        return flight.outgoing[id] == nil ? 1 : flight.lead
    }

    /// Top-most card that is on screen. A card already used as the anchor stays the focus while it remains visible.
    private func focusCard(in entries: [LibraryEntry]) -> Int? {
        if let anchor = tracker.zoomAnchorID,
           let index = entries.firstIndex(where: { $0.id == anchor }),
           tracker.onScreenFrame(anchor) != nil {
            return index
        }
        return entries.firstIndex(where: { tracker.onScreenFrame($0.id) != nil })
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

    private var selectionActions: some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            shareSelectionButton
            Spacer(minLength: 0)
            tidySelectionButton
        }
    }

    private var shareSelectionButton: some View {
        let glass = experiments.libraryHeaderStyle == .glass
        return ShareLink(items: selectedFileURLs) {
            shareSelectionLabel(glass: glass)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Share")
    }

    @ViewBuilder
    private func shareSelectionLabel(glass: Bool) -> some View {
        let symbol = Image(systemName: "square.and.arrow.up")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(DesignTokens.Color.textPrimary)
            .frame(width: 48, height: 48)
        if glass {
            symbol.glassEffect(.regular.interactive(), in: Circle())
        } else {
            symbol
                .background(DesignTokens.Color.surface, in: Circle())
                .overlay {
                    Circle().strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.08), radius: 6, y: 4)
        }
    }

    private var tidySelectionButton: some View {
        let glass = experiments.libraryHeaderStyle == .glass
        let count = selectedIDs.count
        return Button {
            let ids = visibleEntries.map(\.id).filter { selectedIDs.contains($0) }
            guard !ids.isEmpty else { return }
            organizeSession = OrganizeSession(entryIDs: ids)
        } label: {
            tidySelectionLabel(glass: glass, count: count)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tidy \(count) selected")
    }

    @ViewBuilder
    private func tidySelectionLabel(glass: Bool, count: Int) -> some View {
        let face = HStack(spacing: DesignTokens.Spacing.sm) {
            Text("Tidy")
            Text("\(count)")
                .font(DesignTokens.Typography.font(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: true)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(DesignTokens.Color.field, in: Capsule())
        }
        .font(DesignTokens.Typography.button)
        .foregroundStyle(DesignTokens.Color.textOnPrimary)
        .padding(.leading, DesignTokens.Spacing.lg)
        .padding(.trailing, DesignTokens.Spacing.sm)
        .frame(minHeight: 48)
        .fixedSize(horizontal: true, vertical: false)

        if glass {
            face
                .background(DesignTokens.Color.primary, in: Capsule())
                .glassEffect(.regular.tint(DesignTokens.Color.primary).interactive(), in: Capsule())
        } else {
            face
                .background(DesignTokens.Color.primary, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
        }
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
                        .opacity(captionsRevealed ? 1 : 0)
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
        .allowsHitTesting(!zoomAnimating)
    }

    private var selectionBadge: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 22, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(DesignTokens.Color.textOnPrimary, DesignTokens.Color.primary)
            .accessibilityLabel("Selected")
    }

    /// Per-card visibility avoids `onScrollTargetVisibilityChange`, which republishes in the same frame as `scrollPosition`.
    private func observeVisibility(_ isVisible: Bool, id: UUID) {
        guard tracker.noteVisibility(id, isVisible: isVisible) else { return }
        Task { @MainActor in
            tracker.consumeWarmRequest()
            warmNearbyThumbnails()
        }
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
        let thumbURL = entry.thumbnailURL
        let image = thumbURL.flatMap { ThumbnailCache.image(at: $0) }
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
            .libraryFlightClip(
                progress: flight?.progress ?? 1,
                lead: flightLead(for: entry.id),
                outgoingWidth: flight?.outgoing[entry.id]?.width ?? 0
            )
            .contentShape(thumbnailShape)
            .id(thumbURL.map { ThumbnailCache.generation(at: $0) } ?? 0)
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

/// The hidden navigation bar turns the system back swipe off. Turn it back on for a pushed project.
private struct ProjectPopGestureEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let pop = navigationController?.interactivePopGestureRecognizer else { return }
            pop.isEnabled = true
            pop.delegate = ProjectPopGesture.shared
        }
    }
}

private final class ProjectPopGesture: NSObject, UIGestureRecognizerDelegate {
    static let shared = ProjectPopGesture()

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        var responder: UIResponder? = gestureRecognizer.view
        while let current = responder {
            if let navigation = current as? UINavigationController {
                return navigation.viewControllers.count > 1
            }
            responder = current.next
        }
        return false
    }
}

private enum LibraryMotion {
    /// No bounce, so each card lands in its slot without overshooting a neighbor.
    static let zoom = Animation.snappy(duration: 0.22, extraBounce: 0)
    /// Spring length plus its settle tail, before the next step can start.
    static let zoomDuration = 260
    static let edge = Animation.snappy(duration: 0.25, extraBounce: 0)
    static let caption = Animation.easeOut(duration: 0.18)
    /// Starts the flight if the focus card never settles on its corrected center.
    static let settleFallback = 60
}

