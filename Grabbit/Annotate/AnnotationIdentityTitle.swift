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
    let entryID: UUID
    var onClose: () -> Void

    @State private var project = ""
    @State private var name = ""
    @State private var presentedMode: TidyMode?
    @State private var didStartTidy = false
    @State private var organizePhase: OrganizeInlinePhase = .idle
    @State private var suggestedProject = ""
    @State private var suggestedName = ""
    @State private var suggestedConfidence = 0.0
    @State private var suggestedFingerprint = ""
    @State private var organizeTask: Task<Void, Never>?
    @FocusState private var nameFocused: Bool
    @FocusState private var suggestionNameFocused: Bool
    @ObservedObject private var fieldSuggestions = PerFieldSuggestionStore.shared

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
            ZStack {
                Text("Edit details")
                    .font(DesignTokens.Typography.title)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)

                HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
                    drawerCloseButton
                    Spacer(minLength: DesignTokens.Spacing.sm)
                    if showsManualTidyButton {
                        manualTidyButton
                    }
                }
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
                    collapseWhen: nameFocused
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
        case .dailyQueue:
            nameFocused = true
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
        suggestedName = outcome.name
        suggestedProject = outcome.project
        suggestedConfidence = outcome.confidence
        suggestedFingerprint = outcome.fingerprint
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

struct CaptureProjectField: View {
    @Binding var project: String
    var options: [String]
    var suggestedProject: String? = nil
    var customMenu = false
    var suggestionPending = false
    var collapseWhen = false
    var onSubmit: () -> Void = {}

    @State private var menuExpanded = false
    @State private var menuContentHeight: CGFloat = 0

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

    private var showsSuggestedSlot: Bool {
        suggestedLabel != nil || suggestionPending
    }

    private var displayedMenuHeight: CGFloat {
        min(max(menuContentHeight, 0), 280)
    }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "folder.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .padding(.leading, DesignTokens.Spacing.md)
                .accessibilityHidden(true)

            TextField("No project", text: $project)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .onSubmit {
                    menuExpanded = false
                    onSubmit()
                }
                .padding(.leading, DesignTokens.Spacing.sm)
                .padding(.trailing, DesignTokens.Spacing.xs)
                .accessibilityLabel("Project")

            if suggestionPending {
                RabbitHopLoader(size: .compact)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .padding(.trailing, DesignTokens.Spacing.xs)
                    .accessibilityLabel("Suggesting a project")
            }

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
                    menuExpanded.toggle()
                } label: {
                    Image(systemName: menuExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                        .frame(width: 40, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose project")
                .accessibilityValue(menuExpanded ? "Expanded" : "Collapsed")
            } else {
                systemMenu
            }
        }
        .captureFieldChrome()
        .background {
            if customMenu {
                // Measure while closed so the first open already sits above the field.
                GeometryReader { proxy in
                    customProjectMenuRows
                        .frame(width: proxy.size.width)
                        .background {
                            GeometryReader { inner in
                                Color.clear.preference(
                                    key: ProjectMenuContentHeightKey.self,
                                    value: inner.size.height
                                )
                            }
                        }
                        .hidden()
                }
            }
        }
        .onPreferenceChange(ProjectMenuContentHeightKey.self) { menuContentHeight = $0 }
        // Float above the field — don't grow the drawer.
        .overlay(alignment: .top) {
            if customMenu, menuExpanded, displayedMenuHeight > 0 {
                customProjectMenu
                    .offset(y: -(displayedMenuHeight + DesignTokens.Spacing.xs))
            }
        }
        .zIndex(menuExpanded ? 1 : 0)
        .onChange(of: collapseWhen) { _, focused in
            if focused { menuExpanded = false }
        }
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

    private var customProjectMenu: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
        return Group {
            if menuContentHeight > 280 {
                ScrollView { customProjectMenuRows }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: 280)
            } else {
                customProjectMenuRows
            }
        }
        .background(DesignTokens.Color.surface, in: shape)
        .overlay {
            shape.strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.08), radius: 12, y: -6)
    }

    private var customProjectMenuRows: some View {
        VStack(spacing: 0) {
            if showsSuggestedSlot {
                if let suggestedLabel {
                    projectMenuRow(title: suggestedLabel, caption: "Suggested", selected: matches(suggestedLabel)) {
                        choose(suggestedLabel)
                    }
                } else {
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        CursorStyleShimmerText(
                            text: "Suggesting",
                            font: DesignTokens.Typography.body,
                            lineLimit: 1,
                            truncationMode: .tail,
                            voiceOverLabel: "Suggesting a project"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        RabbitHopLoader(size: .compact)
                            .foregroundStyle(DesignTokens.Color.textSecondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, DesignTokens.Spacing.md)
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Suggesting a project")
                }
                menuDivider
            }

            ForEach(regularOptions, id: \.self) { option in
                projectMenuRow(title: option, selected: matches(option)) {
                    choose(option)
                }
            }

            if showsSuggestedSlot || !regularOptions.isEmpty {
                menuDivider
            }

            projectMenuRow(
                title: "No project",
                selected: project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                prominent: false
            ) {
                choose("")
            }
        }
    }

    private var menuDivider: some View {
        Rectangle()
            .fill(DesignTokens.Color.separator)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private func projectMenuRow(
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
        // Matches SettingsView.radioIndicator — darker blue so the ring reads on light surfaces.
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
        project.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(option) == .orderedSame
    }

    private func choose(_ value: String) {
        project = value
        menuExpanded = false
    }
}

struct CaptureFileNameField: View {
    @Binding var name: String
    var focus: FocusState<Bool>.Binding
    var suggestion: String? = nil
    var suggestionPending = false
    var onSubmit: () -> Void = {}

    private var completion: String? {
        let trimmed = suggestion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        if trimmed.caseInsensitiveCompare(name) == .orderedSame { return nil }
        return trimmed
    }

    private var showsSuggestion: Bool {
        suggestionPending || completion != nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            TextField("Name", text: $name)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .focused(focus)
                .submitLabel(.done)
                .onSubmit(onSubmit)
                .accessibilityLabel("File name")
                .padding(.horizontal, DesignTokens.Spacing.md)
                .frame(height: 48)

            if showsSuggestion {
                Rectangle()
                    .fill(DesignTokens.Color.separator)
                    .frame(height: 1)

                if suggestionPending {
                    nameSuggestionPendingInline
                } else if let completion {
                    nameSuggestionInline(completion)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(DesignTokens.Color.field, in: shape)
        .overlay {
            shape.strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
        }
    }

    /// B-style copy nested inside the name field chrome (Medal Game row layout).
    private func nameSuggestionInline(_ completion: String) -> some View {
        Button {
            name = completion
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

    private var nameSuggestionPendingInline: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Text("Suggested")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Color.textSecondary)
            CursorStyleShimmerText(
                text: "Suggesting",
                font: DesignTokens.Typography.body,
                lineLimit: 1,
                truncationMode: .tail,
                voiceOverLabel: "Suggesting a name"
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            RabbitHopLoader(size: .compact)
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Suggesting a name")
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

private struct ProjectMenuContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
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

    func body(content: Content) -> some View {
        ZStack(alignment: .bottom) {
            content
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .environment(\.identityDrawerOverlap, isPresented ? drawerHeight : 0)
            if isPresented {
                Color.black.opacity(0.2)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { isPresented = false }
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            if isPresented {
                CaptureIdentityDrawer(entryID: entryID) {
                    isPresented = false
                }
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: IdentityDrawerHeightKey.self, value: proxy.size.height)
                    }
                }
                .transition(.move(edge: .bottom))
            }
        }
        .onPreferenceChange(IdentityDrawerHeightKey.self) { drawerHeight = $0 }
        .animation(.spring(response: 0.34, dampingFraction: 0.9), value: isPresented)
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
