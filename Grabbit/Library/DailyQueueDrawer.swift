//
//  DailyQueueDrawer.swift
//  Grabbit
//

import Combine
import SwiftUI

/// Scope for the Needs Tidying drawer and badge count.
enum NeedsTidyingScope: Equatable {
    /// Every capture that still needs tidying.
    case all
    /// Captures in one project. `nil` is the unfiled / “No project” bucket.
    case project(String?)
}

/// Lists every capture that needs tidying in the active scope.
/// Runs AI only while the drawer is open, for at most `capacity` on-screen rows.
@MainActor
final class DailyQueueStore: ObservableObject {
    static let shared = DailyQueueStore()
    static let capacity = 6

    @Published var drafts: [DailyQueueDraft] = []
    @Published var scope: NeedsTidyingScope = .all {
        didSet {
            guard oldValue != scope else { return }
            skippedIDs.removeAll()
            visibleIDs.removeAll()
            sync()
        }
    }

    var candidateCount: Int { drafts.count }

    private let library: LibraryStore
    private let experiments: ExperimentSettings
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var visibleIDs: Set<UUID> = []
    private var skippedIDs: Set<UUID> = []
    /// AI only runs while the Needs Tidying drawer is on screen.
    private var isDrawerOpen = false

    private init(library: LibraryStore = .shared, experiments: ExperimentSettings = .shared) {
        self.library = library
        self.experiments = experiments
        library.objectWillChange
            .merge(with: experiments.$multiTidyMode.map { _ in })
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] in self?.sync() }
            .store(in: &cancellables)
        sync()
    }

    /// Call when the drawer appears or disappears so AI pauses off-screen.
    func setDrawerOpen(_ open: Bool) {
        guard isDrawerOpen != open else { return }
        isDrawerOpen = open
        if !open {
            visibleIDs.removeAll()
            pauseAI()
        } else {
            updateAI()
        }
    }

    func accept(id: UUID) -> Bool {
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return false }
        mergeSuggestionsIntoFields(at: index)
        let name = drafts[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = drafts[index].project.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty || !project.isEmpty else { return false }
        let suggestion = RenameSuggestion(
            suggestedName: name.isEmpty ? nil : name,
            suggestedProject: project.isEmpty ? nil : project,
            confidence: drafts[index].confidence == 0 ? 1 : drafts[index].confidence
        )
        _ = library.apply(suggestion: suggestion, to: drafts[index].id, fingerprint: drafts[index].fingerprint)
        tasks.removeValue(forKey: id)?.cancel()
        visibleIDs.remove(id)
        drafts.removeAll { $0.id == id }
        updateAI()
        return true
    }

    /// Drops a draft without saving for this session.
    func deny(id: UUID) {
        guard drafts.contains(where: { $0.id == id }) else { return }
        skippedIDs.insert(id)
        tasks.removeValue(forKey: id)?.cancel()
        visibleIDs.remove(id)
        drafts.removeAll { $0.id == id }
        updateAI()
    }

    /// Applies unused AI suggestions into fields, then saves every draft that can accept.
    @discardableResult
    func acceptAll() -> Int {
        let ids = drafts.filter(Self.canAccept).map(\.id)
        var count = 0
        for id in ids where accept(id: id) {
            count += 1
        }
        return count
    }

    /// When fields still match the capture’s current identity, prefer the AI suggestion.
    private func mergeSuggestionsIntoFields(at index: Int) {
        if let suggested = drafts[index].suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !suggested.isEmpty,
           drafts[index].name.caseInsensitiveCompare(drafts[index].existingName) == .orderedSame {
            drafts[index].name = suggested
        }
        if let suggested = drafts[index].suggestedProject?.trimmingCharacters(in: .whitespacesAndNewlines),
           !suggested.isEmpty,
           drafts[index].project.caseInsensitiveCompare(drafts[index].existingProject) == .orderedSame {
            drafts[index].project = suggested
        }
    }

    var canAcceptAny: Bool {
        drafts.contains(where: Self.canAccept)
    }

    func setVisible(_ id: UUID, isVisible: Bool) {
        guard isDrawerOpen else { return }
        let changed: Bool
        if isVisible {
            changed = visibleIDs.insert(id).inserted
        } else {
            changed = visibleIDs.remove(id) != nil
        }
        guard changed else { return }
        updateAI()
    }

    private static func canAccept(_ draft: DailyQueueDraft) -> Bool {
        draft.phase != .pending && draft.phase != .loading && (
            !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !draft.project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private func sync() {
        guard experiments.multiTidyMode == .tidySuggestions else {
            tasks.values.forEach { $0.cancel() }
            tasks.removeAll()
            drafts.removeAll()
            visibleIDs.removeAll()
            skippedIDs.removeAll()
            isDrawerOpen = false
            return
        }

        let candidates = scopedCandidates()
        let candidateIDs = Set(candidates.map(\.id))
        for draft in drafts where !candidateIDs.contains(draft.id) {
            tasks.removeValue(forKey: draft.id)?.cancel()
            visibleIDs.remove(draft.id)
        }
        drafts.removeAll { !candidateIDs.contains($0.id) }

        let queued = Set(drafts.map(\.id))
        for entry in candidates where !queued.contains(entry.id) {
            appendDraft(for: entry)
        }

        // Keep drawer order aligned with library candidate order.
        let order = Dictionary(uniqueKeysWithValues: candidates.enumerated().map { ($0.element.id, $0.offset) })
        drafts.sort { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }

        updateAI()
    }

    private func scopedCandidates() -> [LibraryEntry] {
        let base: [LibraryEntry]
        switch scope {
        case .all:
            base = library.entries(in: nil)
        case .project(let name):
            if let name {
                base = library.entries(in: name)
            } else {
                base = library.entries(in: nil).filter { $0.projectTag == nil }
            }
        }
        return base.filter { $0.needsTidying && !skippedIDs.contains($0.id) }
    }

    private func appendDraft(for entry: LibraryEntry) {
        let existingProject = entry.projectTag?.name
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        drafts.append(DailyQueueDraft(
            id: entry.id,
            existingName: entry.displayName,
            existingProject: existingProject,
            isRecording: entry.isRecording,
            thumbnailURL: entry.thumbnailURL,
            name: entry.displayName,
            project: existingProject,
            phase: .pending
        ))
    }

    private func pauseAI() {
        for id in Array(tasks.keys) {
            tasks.removeValue(forKey: id)?.cancel()
            if let index = drafts.firstIndex(where: { $0.id == id }), drafts[index].phase == .loading {
                drafts[index].phase = .pending
            }
        }
    }

    private func updateAI() {
        guard isDrawerOpen else {
            pauseAI()
            return
        }

        // Only on-screen rows; finished suggestions free their slot for the next pending.
        let visiblePending = drafts.compactMap { draft -> UUID? in
            guard visibleIDs.contains(draft.id) else { return nil }
            switch draft.phase {
            case .pending, .loading: return draft.id
            case .ready, .empty: return nil
            }
        }
        let aiTargets = Set(visiblePending.prefix(Self.capacity))

        for id in Array(tasks.keys) where !aiTargets.contains(id) {
            tasks.removeValue(forKey: id)?.cancel()
            if let index = drafts.firstIndex(where: { $0.id == id }), drafts[index].phase == .loading {
                drafts[index].phase = .pending
            }
        }

        for id in aiTargets {
            guard let index = drafts.firstIndex(where: { $0.id == id }) else { continue }
            guard drafts[index].phase == .pending, tasks[id] == nil else { continue }
            startAI(at: index)
        }
    }

    private func startAI(at index: Int) {
        let id = drafts[index].id
        guard isDrawerOpen, visibleIDs.contains(id) else { return }
        guard let entry = library.entry(id: id) else {
            drafts[index].phase = .empty
            return
        }
        drafts[index].phase = .loading
        guard let image = CaptureClassifier.cgImage(for: entry) else {
            finish(id: id, result: nil)
            return
        }
        let currentName = entry.displayName
        let projects = library.projectNames
        let siblings = library.siblingIndex(excluding: id)
        tasks[id] = Task { [weak self] in
            let result = await CaptureClassifier.suggest(
                image: image,
                existingProjects: projects,
                currentName: currentName,
                siblingNames: siblings
            )
            guard !Task.isCancelled else { return }
            self?.finish(id: id, result: result)
        }
    }

    private func finish(id: UUID, result: (suggestion: RenameSuggestion, fingerprint: String)?) {
        tasks[id] = nil
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        guard drafts[index].phase == .loading else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            let suggestion = result?.suggestion
            let usable = suggestion?.hasProject == true || suggestion?.hasRename == true
            if let result, let suggestion, usable {
                // Prefill fields with suggestions; previous name is shown under the name field.
                drafts[index].suggestedName = suggestion.suggestedName
                drafts[index].suggestedProject = suggestion.suggestedProject
                if suggestion.hasRename,
                   let name = suggestion.suggestedName?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !name.isEmpty {
                    drafts[index].name = name
                }
                if suggestion.hasProject,
                   let project = suggestion.suggestedProject?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !project.isEmpty {
                    drafts[index].project = project
                }
                drafts[index].confidence = suggestion.confidence
                drafts[index].fingerprint = result.fingerprint
                drafts[index].phase = .ready
            } else {
                drafts[index].phase = .empty
            }
        }
        updateAI()
    }
}

struct DailyQueueDrawer: View {
    @EnvironmentObject private var queue: DailyQueueStore
    var onClose: () -> Void

    /// Leaves a sliver of the library visible above the drawer.
    private static let heightFraction: CGFloat = 0.92
    @StateObject private var projectPicker = ProjectPickerPresenter()

    var body: some View {
        GeometryReader { geo in
            let drawerHeight = geo.size.height * Self.heightFraction - 24
            VStack(alignment: .leading, spacing: 0) {
                header
                if queue.drafts.isEmpty {
                    emptyState
                        .padding(.horizontal, DesignTokens.Spacing.lg)
                    Spacer(minLength: 0)
                } else {
                    ScrollView {
                        cardContent(imageSide: Self.pairCardSide(for: geo.size.width))
                            .padding(.horizontal, DesignTokens.Spacing.lg)
                            .padding(.top, DesignTokens.Spacing.md)
                            .padding(.bottom, DesignTokens.Spacing.sm)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .padding(.top, DesignTokens.Spacing.lg)
            .padding(.bottom, DesignTokens.Spacing.lg)
            .frame(width: geo.size.width, height: drawerHeight, alignment: .top)
            .background {
                UnevenRoundedRectangle(
                    topLeadingRadius: DesignTokens.Spacing.xl,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: DesignTokens.Spacing.xl,
                    style: .continuous
                )
                .fill(DesignTokens.Color.surface)
                .ignoresSafeArea(edges: .bottom)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .environmentObject(projectPicker)
        .overlay {
            if projectPicker.isPresented {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { projectPicker.dismiss() }
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if projectPicker.isPresented {
                ProjectPickerDrawer(
                    currentProject: projectPicker.currentProject,
                    options: projectPicker.options,
                    suggestedProject: projectPicker.suggestedProject,
                    suggestionPending: projectPicker.suggestionPending,
                    onChoose: { projectPicker.choose($0) },
                    onDismiss: { projectPicker.dismiss() }
                )
                .transition(.move(edge: .bottom))
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.9), value: projectPicker.isPresented)
        .onAppear { queue.setDrawerOpen(true) }
        .onDisappear {
            projectPicker.dismiss()
            queue.setDrawerOpen(false)
        }
        .onChange(of: queue.drafts.isEmpty) { _, isEmpty in
            if isEmpty { onClose() }
        }
    }

    private func cardContent(imageSide: CGFloat) -> some View {
        LazyVStack(alignment: .center, spacing: DesignTokens.Spacing.lg + 3 * DesignTokens.Spacing.sm) {
            ForEach($queue.drafts) { $draft in
                DailyQueueRow(
                    draft: $draft,
                    imageSide: imageSide,
                    onAccept: { accept(id: draft.id) },
                    onDeny: { deny(id: draft.id) }
                )
                // Require most of the row on screen so buffered LazyVStack cells don't all fire AI.
                .onScrollVisibilityChange(threshold: 0.55) { isVisible in
                    queue.setVisible(draft.id, isVisible: isVisible)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Same square as a library 2-per-row card: `(width − 2×margin − gutter) / 2`.
    private static func pairCardSide(for width: CGFloat) -> CGFloat {
        let gutters = 2 * LibraryGridMetrics.margin + LibraryGridMetrics.spacing
        return max(0, (width - gutters) / 2)
    }

    private var emptyState: some View {
        Text("Nothing needs tidying here.")
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Color.textPrimary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.vertical, DesignTokens.Spacing.lg)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
            Text("To Tidy")
                .font(DesignTokens.Typography.title)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .lineLimit(1)

            Text("\(queue.drafts.count)")
                .font(DesignTokens.Typography.title)
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.spring(response: 0.32, dampingFraction: 0.9), value: queue.drafts.count)
                .accessibilityLabel("\(queue.drafts.count) remaining")

            Spacer(minLength: DesignTokens.Spacing.sm)

            if queue.drafts.count > 1 {
                Button("Accept All") { confirmAll() }
                    .font(DesignTokens.Typography.button)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                    .opacity(queue.canAcceptAny ? 1 : 0.4)
                    .disabled(!queue.canAcceptAny)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Accept All")
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(DesignTokens.Color.field, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.bottom, DesignTokens.Spacing.md)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DesignTokens.Color.separator.opacity(0.45))
                .frame(height: 1)
        }
    }

    private func accept(id: UUID) {
        var accepted = false
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            accepted = queue.accept(id: id)
        }
        if accepted, queue.drafts.isEmpty { onClose() }
    }

    private func deny(id: UUID) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            queue.deny(id: id)
        }
        if queue.drafts.isEmpty { onClose() }
    }

    private func confirmAll() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            _ = queue.acceptAll()
        }
        if queue.drafts.isEmpty { onClose() }
    }
}

private struct DailyQueueRow: View {
    @Binding var draft: DailyQueueDraft
    var imageSide: CGFloat
    var onAccept: () -> Void
    var onDeny: () -> Void

    private var canAccept: Bool {
        draft.phase != .pending && draft.phase != .loading && (
            !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !draft.project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private var suggestionPending: Bool {
        draft.phase == .loading
    }

    private var projectSuggestion: String? {
        guard draft.phase == .ready || draft.phase == .loading else { return nil }
        return draft.suggestedProject
    }

    /// Show prior identity when name or project no longer matches what was on the capture.
    private var showsPreviousIdentity: Bool {
        guard draft.phase == .ready || draft.phase == .empty else { return false }
        let nameChanged = draft.name.caseInsensitiveCompare(draft.existingName) != .orderedSame
        let projectChanged = draft.project.caseInsensitiveCompare(draft.existingProject) != .orderedSame
        return nameChanged || projectChanged
    }

    private var previousIdentityText: String {
        let project = draft.existingProject.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectLabel = project.isEmpty ? "No project" : project
        return "Previously \(projectLabel), \(draft.existingName)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            thumbnail
                .frame(width: imageSide, height: imageSide)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous))
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)

            DailyQueueFields(
                project: $draft.project,
                name: $draft.name,
                suggestedProject: projectSuggestion,
                suggestionPending: suggestionPending
            )

            if draft.phase == .empty {
                Text("No suggestions")
                    .font(DesignTokens.Typography.font(size: 13))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: DesignTokens.Spacing.sm) {
                Button(action: onDeny) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                        .frame(width: 48, height: 48)
                        .background(DesignTokens.Color.field, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                                .strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")

                Button(action: onAccept) {
                    ZStack {
                        Text("Accept")
                            .opacity(suggestionPending ? 0 : 1)
                        if suggestionPending {
                            RabbitHopLoader(size: .button)
                                .foregroundStyle(DesignTokens.Color.textOnPrimary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(GrabbitButtonStyle(prominent: true, fillsWidth: true))
                .disabled(!canAccept)
                .accessibilityLabel(suggestionPending ? "Tidying" : "Accept")
            }

            if showsPreviousIdentity {
                previousIdentityLabel
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(draft.existingName)
    }

    private var previousIdentityLabel: some View {
        Text(previousIdentityText)
            .font(DesignTokens.Typography.font(size: 13, weight: .regular))
            .foregroundStyle(DesignTokens.Color.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(previousIdentityText)
    }

    private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
        let image = draft.thumbnailURL.flatMap { UIImage(contentsOfFile: $0.path) }
        return ZStack {
            shape.fill(DesignTokens.Color.separator)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFill()
            } else {
                Image(systemName: draft.isRecording ? "video" : "photo")
                    .foregroundStyle(DesignTokens.Color.textSecondary)
            }
        }
    }
}

private struct DailyQueueFields: View {
    @Binding var project: String
    @Binding var name: String
    var suggestedProject: String? = nil
    var suggestionPending = false
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var projectPicker: ProjectPickerPresenter
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            CaptureProjectField(
                project: $project,
                options: library.projectNames,
                suggestedProject: suggestedProject,
                customMenu: true,
                suggestionPending: suggestionPending,
                onRequestPicker: presentProjectPicker
            ) {
                nameFocused = true
            }
            CaptureFileNameField(
                name: $name,
                focus: $nameFocused,
                suggestionPending: suggestionPending,
                pendingLabel: suggestionPending ? "Grabbing suggestion..." : nil
            )
        }
    }

    private func presentProjectPicker() {
        projectPicker.present(
            current: project,
            options: library.projectNames,
            suggested: suggestedProject,
            pending: suggestionPending
        ) { project = $0 }
    }
}

struct DailyQueueDraft: Identifiable {
    enum Phase: Equatable {
        /// In the list; AI has not started (off-screen or waiting for a slot).
        case pending
        case loading
        case ready
        case empty
    }

    let id: UUID
    var existingName: String
    var existingProject: String
    var isRecording: Bool
    var thumbnailURL: URL?
    var name = ""
    var project = ""
    /// AI name suggestion (field is prefilled with this when ready).
    var suggestedName: String? = nil
    /// AI project suggestion kept separately so the picker can pin it to the top.
    var suggestedProject: String? = nil
    var confidence = 0.0
    var fingerprint = ""
    var phase: Phase = .pending
}
