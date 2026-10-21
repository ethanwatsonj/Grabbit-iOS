//
//  AnnotationIdentityTitle.swift
//  Grabbit
//

import SwiftUI
import UIKit

struct AnnotationIdentityTitle: View {
    @EnvironmentObject private var library: LibraryStore
    let entryID: UUID
    var onEdit: () -> Void

    private var entry: LibraryEntry? {
        library.entry(id: entryID)
    }

    var body: some View {
        Button(action: onEdit) {
            VStack(alignment: .leading, spacing: 0) {
                Text(entry?.projectTag?.name ?? "No project")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .lineLimit(1)
                Text(entry?.displayName ?? "Untitled")
                    .font(DesignTokens.Typography.button)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit details")
    }
}

struct CaptureIdentityDrawer: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var experiments: ExperimentSettings
    @EnvironmentObject private var projectPicker: ProjectPickerPresenter
    let entryID: UUID
    var onClose: () -> Void

    @State private var project: String
    @State private var name: String
    @State private var presentedMode: TidyMode?
    @State private var didStartTidy = false
    @State private var organizePhase: OrganizeInlinePhase = .idle
    @State private var suggestedProject: String
    @State private var suggestedName: String
    @State private var suggestedConfidence: Double
    @State private var suggestedFingerprint: String
    @State private var organizeTask: Task<Void, Never>?
    @FocusState private var nameFocused: Bool
    @FocusState private var suggestionNameFocused: Bool
    @ObservedObject private var fieldSuggestions = PerFieldSuggestionStore.shared

    init(entryID: UUID, onClose: @escaping () -> Void) {
        self.entryID = entryID
        self.onClose = onClose
        // Seed identity + warmed suggestions before the first layout so the
        // suggest bar participates in the drawer slide instead of inserting
        // at its final position after `onAppear`.
        let entry = LibraryStore.shared.entry(id: entryID)
        _project = State(initialValue: entry?.projectTag?.name ?? "")
        _name = State(initialValue: entry?.displayName ?? "")
        let outcome = PerFieldSuggestionStore.shared.outcome
        if let outcome, outcome.entryID == entryID {
            _suggestedProject = State(initialValue: outcome.project)
            _suggestedName = State(initialValue: outcome.name)
            _suggestedConfidence = State(initialValue: outcome.confidence)
            _suggestedFingerprint = State(initialValue: outcome.fingerprint)
        } else {
            _suggestedProject = State(initialValue: "")
            _suggestedName = State(initialValue: "")
            _suggestedConfidence = State(initialValue: 0)
            _suggestedFingerprint = State(initialValue: "")
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var mode: TidyMode {
        presentedMode ?? experiments.tidyMode
    }

    private var showsManualTidyButton: Bool {
        mode == .manual
    }

    private var usesLockedSuggestion: Bool {
        mode == .manual || mode == .autoDrawer
    }

    private var showsSuggestion: Bool {
        usesLockedSuggestion && (organizePhase == .suggestion || organizePhase == .rejecting)
    }

    private var canAcceptSuggestion: Bool {
        let cleanedName = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedProject = suggestedProject.trimmingCharacters(in: .whitespacesAndNewlines)
        return !cleanedName.isEmpty || !cleanedProject.isEmpty
    }

    private var locksExistingFields: Bool {
        usesLockedSuggestion && (organizePhase == .loading || showsSuggestion)
    }

    private var showsPerFieldLoader: Bool {
        mode == .perField && fieldSuggestions.isPreparing(entryID)
    }

    private var perFieldProjectSuggestion: String? {
        guard mode == .perField else { return nil }
        let trimmed = suggestedProject.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keep the suggestion even when it matches the field so the menu can pin
        // it at the top with the selection check on that row.
        return trimmed.isEmpty ? nil : trimmed
    }

    private var perFieldNameSuggestion: String? {
        guard mode == .perField else { return nil }
        let trimmed = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.caseInsensitiveCompare(name) == .orderedSame { return nil }
        return trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
                Text("Edit details")
                    .font(DesignTokens.Typography.title)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if showsManualTidyButton {
                    manualTidyButton
                } else if showsPerFieldLoader {
                    RabbitHopLoader(size: .button)
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .accessibilityLabel("Tidying")
                }

                drawerCloseButton
            }

            if locksExistingFields {
                existingIdentityText
            } else {
                CaptureProjectField(
                    project: $project,
                    options: library.projectNames,
                    suggestedProject: perFieldProjectSuggestion,
                    customMenu: mode == .perField,
                    suggestionPending: fieldSuggestions.isPreparing(entryID),
                    onRequestPicker: mode == .perField ? { presentProjectPicker() } : nil
                ) {
                    nameFocused = true
                }
                CaptureFileNameField(
                    name: $name,
                    focus: $nameFocused,
                    suggestion: perFieldNameSuggestion,
                    suggestionPending: fieldSuggestions.isPreparing(entryID),
                    onSubmit: save
                )
            }

            if showsSuggestion {
                Group {
                    if mode == .manual {
                        manualSuggestionFields
                    } else {
                        suggestionFields
                    }
                }
                .scaleEffect(organizePhase == .rejecting ? 0.96 : 1, anchor: .top)
                .opacity(organizePhase == .rejecting ? 0 : 1)
            } else if usesLockedSuggestion, organizePhase == .loading {
                manualLoadingFields
            } else if usesLockedSuggestion, organizePhase == .none {
                Text("No suggestions — set Project manually, or try Tidy again.")
                    .font(DesignTokens.Typography.font(size: 13))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !locksExistingFields {
                Button("Save", action: save)
                    .buttonStyle(GrabbitButtonStyle(prominent: true, fillsWidth: true))
                    .disabled(!canSave)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.top, DesignTokens.Spacing.xl)
        .padding(.bottom, DesignTokens.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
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
        .onAppear(perform: start)
        .onDisappear { organizeTask?.cancel() }
        .onChange(of: fieldSuggestions.outcome) { _, outcome in
            applyFieldOutcome(outcome)
            applyAutoDrawerOutcome(outcome)
        }
    }

    private var drawerCloseButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }

    private var manualTidyButton: some View {
        Button(action: manualTidyAction) {
            ZStack {
                Text("Save")
                    .opacity(organizePhase == .suggestion ? 1 : 0)
                Text("Tidy")
                    .opacity(organizePhase == .loading || organizePhase == .suggestion ? 0 : 1)
                if organizePhase == .loading {
                    RabbitHopLoader(size: .button)
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(GrabbitButtonStyle(prominent: organizePhase == .suggestion))
        .disabled(organizePhase == .loading || (organizePhase == .suggestion && !canAcceptSuggestion))
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(manualTidyAccessibilityLabel)
    }

    private var manualTidyAccessibilityLabel: String {
        switch organizePhase {
        case .loading: "Tidying"
        case .suggestion: "Save"
        default: "Tidy"
        }
    }

    private var existingIdentityText: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(projectLabel)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .lineLimit(1)
            Text(nameLabel)
                .font(DesignTokens.Typography.button)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(projectLabel), \(nameLabel)")
    }

    private var projectLabel: String {
        let trimmed = project.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "No project" : trimmed
    }

    private var nameLabel: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled" : trimmed
    }

    private var manualSuggestionFields: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            CaptureProjectField(project: $suggestedProject, options: library.projectNames) {
                suggestionNameFocused = true
            }
            CaptureFileNameField(name: $suggestedName, focus: $suggestionNameFocused)
        }
    }

    private var manualLoadingFields: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            CaptureLockedProjectField(project: "", isLoading: true, placeholder: "Suggesting project")
            CaptureLockedFileNameField(name: "", isLoading: true, placeholder: "Suggesting name", showsLoader: false)
        }
    }

    private var suggestionFields: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            CaptureProjectField(project: $suggestedProject, options: library.projectNames) {
                suggestionNameFocused = true
            }
            CaptureFileNameField(name: $suggestedName, focus: $suggestionNameFocused)

            HStack(spacing: DesignTokens.Spacing.sm) {
                Text("Suggesting")
                    .font(DesignTokens.Typography.font(size: 13))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                Spacer(minLength: 0)
                organizeDecisionButton(systemName: "checkmark", label: "Accept rename and project", action: acceptSuggestion)
                organizeDecisionButton(systemName: "xmark", label: "Dismiss suggestion", action: denySuggestion)
            }
        }
    }

    private func organizeDecisionButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .frame(width: 36, height: 36)
                .background(DesignTokens.Color.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                        .strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func start() {
        load()
        guard !didStartTidy else { return }
        didStartTidy = true
        let mode = experiments.tidyMode
        presentedMode = mode
        switch mode {
        case .autoDrawer:
            beginAutoDrawerSuggest()
        case .perField:
            nameFocused = false
            beginFieldSuggest()
        case .manual:
            nameFocused = false
        }
    }

    private func load() {
        let entry = library.entry(id: entryID)
        project = entry?.projectTag?.name ?? ""
        name = entry?.displayName ?? ""
    }

    private func manualTidyAction() {
        if organizePhase == .suggestion {
            acceptSuggestion()
            if organizePhase == .idle { onClose() }
            return
        }
        beginOrganize()
    }

    private func beginFieldSuggest() {
        fieldSuggestions.prepare(entryID: entryID, library: library)
        applyFieldOutcome(fieldSuggestions.outcome)
    }

    /// Uses the suggestion warmed when annotation opened; shows loading only if still in flight.
    private func beginAutoDrawerSuggest() {
        nameFocused = false
        suggestionNameFocused = false
        fieldSuggestions.prepare(entryID: entryID, library: library)
        if applyAutoDrawerOutcome(fieldSuggestions.outcome) { return }
        if fieldSuggestions.isPreparing(entryID) {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                organizePhase = .loading
            }
            return
        }
        beginOrganize()
    }

    private func applyFieldOutcome(_ outcome: PerFieldSuggestionStore.Outcome?) {
        guard mode == .perField, let outcome, outcome.entryID == entryID else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            suggestedName = outcome.name
            suggestedProject = outcome.project
            suggestedConfidence = outcome.confidence
            suggestedFingerprint = outcome.fingerprint
        }
    }

    /// Applies a preloaded automatic suggestion. Returns true when this entry's result was consumed.
    @discardableResult
    private func applyAutoDrawerOutcome(_ outcome: PerFieldSuggestionStore.Outcome?) -> Bool {
        guard mode == .autoDrawer, let outcome, outcome.entryID == entryID else { return false }
        // Only first open / in-flight wait — don't revive a dismissed suggestion.
        guard organizePhase == .idle || organizePhase == .loading else { return false }
        let cleanedName = outcome.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedProject = outcome.project.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSuggestion = !cleanedName.isEmpty || !cleanedProject.isEmpty
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            if hasSuggestion {
                suggestedName = cleanedName.isEmpty ? name : cleanedName
                suggestedProject = cleanedProject
                suggestedConfidence = outcome.confidence
                suggestedFingerprint = outcome.fingerprint
                organizePhase = .suggestion
            } else {
                organizePhase = .none
            }
        }
        return true
    }

    private func beginOrganize() {
        nameFocused = false
        suggestionNameFocused = false
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            organizePhase = .loading
        }
        organizeTask?.cancel()
        organizeTask = Task { await runOrganize() }
    }

    private func runOrganize() async {
        guard let fetched = await fetchSuggestion() else {
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                organizePhase = .none
            }
            return
        }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            suggestedName = fetched.suggestion.suggestedName ?? fetched.currentName
            suggestedProject = fetched.suggestion.suggestedProject ?? ""
            suggestedConfidence = fetched.suggestion.confidence
            suggestedFingerprint = fetched.fingerprint
            organizePhase = .suggestion
        }
    }

    private func fetchSuggestion() async -> FetchedOrganizeSuggestion? {
        guard let entry = library.entry(id: entryID),
              let image = CaptureClassifier.cgImage(for: entry) else { return nil }
        let currentName = entry.displayName
        let projects = library.projectNames
        let siblings = library.siblingIndex(excluding: entryID)
        let result = await CaptureClassifier.suggest(
            image: image,
            existingProjects: projects,
            currentName: currentName,
            siblingNames: siblings
        )
        guard !Task.isCancelled, let result else { return nil }
        let suggestion = result.suggestion
        guard suggestion.hasProject || suggestion.hasRename else { return nil }
        return FetchedOrganizeSuggestion(
            suggestion: suggestion,
            fingerprint: result.fingerprint,
            currentName: currentName
        )
    }

    private func acceptSuggestion() {
        let cleanedName = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedProject = suggestedProject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty || !cleanedProject.isEmpty else { return }
        let suggestion = RenameSuggestion(
            suggestedName: cleanedName.isEmpty ? nil : cleanedName,
            suggestedProject: cleanedProject.isEmpty ? nil : cleanedProject,
            confidence: suggestedConfidence == 0 ? 1 : suggestedConfidence
        )
        _ = library.apply(suggestion: suggestion, to: entryID, fingerprint: suggestedFingerprint)
        if let entry = library.entry(id: entryID) {
            name = entry.displayName
            project = entry.projectTag?.name ?? ""
        }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            organizePhase = .idle
        }
    }

    private func denySuggestion() {
        withAnimation(.easeOut(duration: 0.28)) {
            organizePhase = .rejecting
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard organizePhase == .rejecting else { return }
            organizePhase = .idle
        }
    }

    private func presentProjectPicker() {
        projectPicker.present(
            current: project,
            options: library.projectNames,
            suggested: perFieldProjectSuggestion,
            pending: fieldSuggestions.isPreparing(entryID)
        ) { project = $0 }
    }

    private func save() {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty, let entry = library.entry(id: entryID) else { return }
        if cleanedName != entry.displayName {
            guard library.rename(id: entryID, to: cleanedName) else { return }
        }
        let currentProject = entry.projectTag?.name ?? ""
        let nextProject = project.trimmingCharacters(in: .whitespacesAndNewlines)
        if nextProject.caseInsensitiveCompare(currentProject) != .orderedSame {
            let applied = nextProject.isEmpty
                ? library.setProject(id: entryID, name: nil)
                : library.setProject(id: entryID, name: nextProject)
            guard applied else { return }
        }
        onClose()
    }

}

/// Host-owned presentation for the temp project picker drawer.
@MainActor
final class ProjectPickerPresenter: ObservableObject {
    @Published var isPresented = false
    @Published private(set) var currentProject = ""
    private(set) var options: [String] = []
    private(set) var suggestedProject: String?
    private(set) var suggestionPending = false
    private var onSelect: ((String) -> Void)?

    func present(
        current: String,
        options: [String],
        suggested: String?,
        pending: Bool,
        onSelect: @escaping (String) -> Void
    ) {
        currentProject = current
        self.options = options
        suggestedProject = suggested
        suggestionPending = pending
        self.onSelect = onSelect
        isPresented = true
    }

    func choose(_ value: String) {
        onSelect?(value)
        dismiss()
    }

    func dismiss() {
        isPresented = false
        onSelect = nil
    }
}

/// Discord-style temp bottom drawer for choosing a project (single-select).
struct ProjectPickerDrawer: View {
    var currentProject: String
    var options: [String]
    var suggestedProject: String? = nil
    var suggestionPending = false
    var onChoose: (String) -> Void
    var onDismiss: () -> Void

    @State private var query = ""
    @State private var dragOffset: CGFloat = 0
    @FocusState private var searchFocused: Bool

    private static let heightFraction: CGFloat = 0.62
    private static let searchThreshold = 8

    private var sortedOptions: [String] {
        options.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var suggestedLabel: String? {
        let trimmed = suggestedProject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var showsSearch: Bool {
        options.count >= Self.searchThreshold
    }

    private var showsSuggestedSlot: Bool {
        guard suggestedLabel != nil || suggestionPending else { return false }
        guard !trimmedQuery.isEmpty else { return true }
        guard let suggestedLabel else { return false }
        return suggestedLabel.localizedCaseInsensitiveContains(trimmedQuery)
    }

    private var regularOptions: [String] {
        let base: [String]
        if let suggestedLabel {
            base = sortedOptions.filter { $0.caseInsensitiveCompare(suggestedLabel) != .orderedSame }
        } else {
            base = sortedOptions
        }
        guard !trimmedQuery.isEmpty else { return base }
        return base.filter { $0.localizedCaseInsensitiveContains(trimmedQuery) }
    }

    var body: some View {
        GeometryReader { geo in
            let drawerHeight = geo.size.height * Self.heightFraction
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    handle
                    header
                }
                .contentShape(Rectangle())
                .gesture(dismissDrag)

                if showsSearch {
                    searchField
                        .padding(.horizontal, DesignTokens.Spacing.lg)
                        .padding(.bottom, DesignTokens.Spacing.md)
                }
                ScrollView {
                    listRows
                        .padding(.horizontal, DesignTokens.Spacing.lg)
                        .padding(.bottom, DesignTokens.Spacing.lg)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .padding(.top, DesignTokens.Spacing.sm)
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
            .offset(y: dragOffset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    private var handle: some View {
        Capsule()
            .fill(DesignTokens.Color.separator)
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.bottom, DesignTokens.Spacing.sm)
            .accessibilityHidden(true)
    }

    private var header: some View {
        Text("Choose project")
            .font(DesignTokens.Typography.title)
            .foregroundStyle(DesignTokens.Color.textPrimary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DesignTokens.Spacing.lg)
            .padding(.bottom, DesignTokens.Spacing.md)
            .accessibilityAddTraits(.isHeader)
    }

    private var searchField: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .accessibilityHidden(true)
            TextField("Search projects", text: $query)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searchFocused)
                .submitLabel(.done)
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .captureFieldChrome()
        .accessibilityLabel("Search projects")
    }

    private var listRows: some View {
        VStack(spacing: 0) {
            if showsSuggestedSlot {
                if let suggestedLabel {
                    projectPickerRow(
                        title: suggestedLabel,
                        caption: "Suggested",
                        selected: matches(suggestedLabel)
                    ) {
                        onChoose(suggestedLabel)
                    }
                } else {
                    CursorStyleShimmerText(
                        text: "Suggesting",
                        font: DesignTokens.Typography.body,
                        lineLimit: 1,
                        truncationMode: .tail,
                        voiceOverLabel: "Suggesting a project"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DesignTokens.Spacing.md)
                    .padding(.vertical, 12)
                    .accessibilityLabel("Suggesting a project")
                }
                rowDivider
            }

            ForEach(regularOptions, id: \.self) { option in
                projectPickerRow(title: option, selected: matches(option)) {
                    onChoose(option)
                }
            }

            if showsSuggestedSlot || !regularOptions.isEmpty {
                rowDivider
            }

            if trimmedQuery.isEmpty || "No project".localizedCaseInsensitiveContains(trimmedQuery) {
                projectPickerRow(
                    title: "No project",
                    selected: currentProject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    prominent: false
                ) {
                    onChoose("")
                }
            }
        }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(DesignTokens.Color.separator)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private func projectPickerRow(
        title: String,
        caption: String? = nil,
        selected: Bool,
        prominent: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                VStack(alignment: .leading, spacing: 1) {
                    if let caption {
                        Text(caption)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(DesignTokens.Color.textSecondary)
                    }
                    Text(title)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(prominent ? DesignTokens.Color.textPrimary : DesignTokens.Color.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: DesignTokens.Spacing.sm)
                projectRadioIndicator(selected: selected)
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
            .padding(.vertical, caption == nil ? 12 : 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(caption == nil ? title : "\(caption ?? ""), \(title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func projectRadioIndicator(selected: Bool) -> some View {
        let selectedColor = Color(hex: DesignTokens.Palette.blue[3])
        return ZStack {
            Circle()
                .fill(selected ? selectedColor : Color.clear)
            Circle()
                .strokeBorder(
                    selected ? selectedColor : DesignTokens.Color.textSecondary.opacity(0.45),
                    lineWidth: 1.5
                )
            if selected {
                Circle()
                    .fill(Color.white)
                    .frame(width: 8, height: 8)
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }

    private func matches(_ option: String) -> Bool {
        currentProject.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(option) == .orderedSame
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                dragOffset = max(0, value.translation.height)
            }
            .onEnded { value in
                if value.translation.height > 120 || value.predictedEndTranslation.height > 220 {
                    onDismiss()
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) {
                        dragOffset = 0
                    }
                }
            }
    }
}

struct CaptureProjectField: View {
    @Binding var project: String
    var options: [String]
    var suggestedProject: String? = nil
    var customMenu = false
    var suggestionPending = false
    /// When `customMenu` is true, chevron asks the host to present `ProjectPickerDrawer`.
    var onRequestPicker: (() -> Void)? = nil
    var onSubmit: () -> Void = {}

    private var sortedOptions: [String] {
        options.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var suggestedLabel: String? {
        let trimmed = suggestedProject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private var regularOptions: [String] {
        guard let suggestedLabel else { return sortedOptions }
        return sortedOptions.filter { $0.caseInsensitiveCompare(suggestedLabel) != .orderedSame }
    }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "folder.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .padding(.leading, DesignTokens.Spacing.md)
                .accessibilityHidden(true)

            ZStack(alignment: .leading) {
                TextField(
                    "",
                    text: $project,
                    prompt: Text(suggestionPending ? "" : "No project")
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                )
                .font(DesignTokens.Typography.body)
                .foregroundStyle(suggestionPending ? .clear : DesignTokens.Color.textPrimary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .onSubmit(onSubmit)
                .accessibilityLabel(suggestionPending ? "Project, tidying" : "Project")

                if suggestionPending {
                    CursorStyleShimmerText(
                        text: project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "No project"
                            : project,
                        font: DesignTokens.Typography.body,
                        idleColor: project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? DesignTokens.Color.textSecondary
                            : DesignTokens.Color.textPrimary,
                        lineLimit: 1,
                        truncationMode: .tail,
                        voiceOverLabel: "Project, tidying"
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .padding(.leading, DesignTokens.Spacing.sm)
            .padding(.trailing, DesignTokens.Spacing.xs)

            Rectangle()
                .fill(DesignTokens.Color.separator)
                .frame(width: 1, height: 22)
                .accessibilityHidden(true)

            if customMenu {
                Button {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil,
                        from: nil,
                        for: nil
                    )
                    onRequestPicker?()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                        .frame(width: 40, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose project")
            } else {
                systemMenu
            }
        }
        .captureFieldChrome()
    }

    private var systemMenu: some View {
        Menu {
            if let suggestedLabel {
                Button {
                    project = suggestedLabel
                } label: {
                    Text("Suggested")
                    Text(suggestedLabel)
                }
                Divider()
            }
            Button("No project") { project = "" }
            if !regularOptions.isEmpty {
                Divider()
            }
            ForEach(regularOptions, id: \.self) { option in
                Button(option) { project = option }
            }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .frame(width: 40, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose project")
    }
}

struct CaptureFileNameField: View {
    @Binding var name: String
    var focus: FocusState<Bool>.Binding
    var suggestion: String? = nil
    var suggestionPending = false
    /// When pending, overrides the shimmer label (defaults to current name or “Name”).
    var pendingLabel: String? = nil
    var onSubmit: () -> Void = {}

    private var completion: String? {
        let trimmed = suggestion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        if trimmed.caseInsensitiveCompare(name) == .orderedSame { return nil }
        return trimmed
    }

    private var pendingDisplayText: String {
        if let pendingLabel, !pendingLabel.isEmpty { return pendingLabel }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Name" : trimmed
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .leading) {
                TextField(
                    "",
                    text: $name,
                    prompt: Text(suggestionPending ? "" : "Name")
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                )
                .font(DesignTokens.Typography.body)
                .foregroundStyle(suggestionPending ? .clear : DesignTokens.Color.textPrimary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .focused(focus)
                .submitLabel(.done)
                .onSubmit(onSubmit)
                .accessibilityLabel(suggestionPending ? "File name, tidying" : "File name")

                if suggestionPending {
                    CursorStyleShimmerText(
                        text: pendingDisplayText,
                        font: DesignTokens.Typography.body,
                        idleColor: DesignTokens.Color.textSecondary,
                        lineLimit: 1,
                        truncationMode: .tail,
                        voiceOverLabel: pendingLabel ?? "File name, tidying"
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
            .frame(height: 48)

            if let completion {
                nameSuggestionRow(completion)
                    .transition(Self.suggestionRowTransition)
            }
        }
        .frame(maxWidth: .infinity)
        .background(DesignTokens.Color.field, in: shape)
        .overlay {
            shape.strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
        }
        .clipped()
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: completion)
    }

    /// Unfurls from the name field; accepting slides the suggestion back up into it
    /// (not a bottom-clip collapse that reads as the existing text sliding down).
    private static var suggestionRowTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity
                .combined(with: .offset(y: -10))
                .combined(with: .scale(scale: 0.97, anchor: .top)),
            removal: .opacity.combined(with: .offset(y: -36))
        )
    }

    /// B-style copy nested inside the name field chrome (Medal Game row layout).
    private func nameSuggestionRow(_ completion: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(DesignTokens.Color.separator)
                .frame(height: 1)
            nameSuggestionInline(completion)
        }
    }

    private func nameSuggestionInline(_ completion: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                name = completion
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sm) {
                Text("Suggested")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                Text(completion)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, DesignTokens.Spacing.md)
                    .padding(.vertical, 8)
                    .background(
                        DesignTokens.Color.surface,
                        in: Capsule(style: .continuous)
                    )
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DesignTokens.Spacing.md)
            .padding(.vertical, DesignTokens.Spacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(SuggestionPressButtonStyle())
        .accessibilityLabel("Use suggested name \(completion)")
    }

}

private struct SuggestionPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct FetchedOrganizeSuggestion {
    let suggestion: RenameSuggestion
    let fingerprint: String
    let currentName: String
}

private struct CaptureLockedProjectField: View {
    let project: String
    var isLoading: Bool
    var placeholder = "No project"

    private var label: String {
        let trimmed = project.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? placeholder : trimmed
    }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "folder.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .padding(.leading, DesignTokens.Spacing.md)
                .accessibilityHidden(true)

            CursorStyleShimmerText(
                text: label,
                isShimmering: isLoading,
                font: DesignTokens.Typography.body,
                idleColor: project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? DesignTokens.Color.textSecondary
                    : DesignTokens.Color.textPrimary,
                lineLimit: 1,
                truncationMode: .tail,
                voiceOverLabel: isLoading ? "\(label), tidying" : label
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, DesignTokens.Spacing.sm)
            .padding(.trailing, DesignTokens.Spacing.xs)
        }
        .captureFieldChrome()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isLoading ? "Project, tidying" : "Project")
    }
}

private struct CaptureLockedFileNameField: View {
    let name: String
    var isLoading: Bool
    var placeholder = "Name"
    var showsLoader = true

    private var label: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? placeholder : trimmed
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            CursorStyleShimmerText(
                text: label,
                isShimmering: isLoading,
                font: DesignTokens.Typography.body,
                idleColor: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? DesignTokens.Color.textSecondary
                    : DesignTokens.Color.textPrimary,
                lineLimit: 1,
                truncationMode: .tail,
                voiceOverLabel: isLoading ? "\(label), tidying" : label
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            if isLoading, showsLoader {
                RabbitHopLoader(size: .compact)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .accessibilityLabel("Tidying")
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .captureFieldChrome()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isLoading ? "File name, tidying" : "File name")
    }
}

extension View {
    func captureFieldChrome() -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
        return frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(DesignTokens.Color.field, in: shape)
            .overlay {
                shape.strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
            }
    }
}

private enum OrganizeInlinePhase: Equatable {
    case idle
    case loading
    case suggestion
    case rejecting
    case none
}

private struct IdentityDrawerHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct CaptureIdentityDrawerModifier: ViewModifier {
    @Binding var isPresented: Bool
    let entryID: UUID
    @State private var drawerHeight: CGFloat = 0
    @StateObject private var projectPicker = ProjectPickerPresenter()

    func body(content: Content) -> some View {
        ZStack(alignment: .bottom) {
            content
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .environment(\.identityDrawerOverlap, isPresented ? drawerHeight : 0)
            if isPresented {
                Color.black.opacity(0.2)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if projectPicker.isPresented {
                            projectPicker.dismiss()
                        } else {
                            isPresented = false
                        }
                    }
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            if isPresented {
                CaptureIdentityDrawer(entryID: entryID) {
                    projectPicker.dismiss()
                    isPresented = false
                }
                .environmentObject(projectPicker)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: IdentityDrawerHeightKey.self, value: proxy.size.height)
                    }
                }
                .transition(.move(edge: .bottom))
            }
            if projectPicker.isPresented {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { projectPicker.dismiss() }
                    .accessibilityHidden(true)
                    .transition(.opacity)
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
        .onPreferenceChange(IdentityDrawerHeightKey.self) { drawerHeight = $0 }
        .onChange(of: isPresented) { _, open in
            if !open { projectPicker.dismiss() }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.9), value: isPresented)
        .animation(.spring(response: 0.34, dampingFraction: 0.9), value: projectPicker.isPresented)
    }
}

private struct IdentityDrawerOverlapKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var identityDrawerOverlap: CGFloat {
        get { self[IdentityDrawerOverlapKey.self] }
        set { self[IdentityDrawerOverlapKey.self] = newValue }
    }
}

struct IdentityDrawerClearance: ViewModifier {
    @Environment(\.identityDrawerOverlap) private var overlap

    func body(content: Content) -> some View {
        content
            .padding(.bottom, overlap)
            .animation(.spring(response: 0.34, dampingFraction: 0.9), value: overlap)
    }
}

extension View {
    func captureIdentityDrawer(isPresented: Binding<Bool>, entryID: UUID) -> some View {
        modifier(CaptureIdentityDrawerModifier(isPresented: isPresented, entryID: entryID))
    }
}
