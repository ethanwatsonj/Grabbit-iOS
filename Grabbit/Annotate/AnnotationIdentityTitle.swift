//
//  AnnotationIdentityTitle.swift
//  Grabbit
//

import SwiftUI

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
    let entryID: UUID
    var onClose: () -> Void

    @State private var project = ""
    @State private var name = ""
    @State private var organizePhase: OrganizeInlinePhase = .idle
    @State private var suggestedProject = ""
    @State private var suggestedName = ""
    @State private var suggestedConfidence = 0.0
    @State private var suggestedFingerprint = ""
    @State private var organizeTask: Task<Void, Never>?
    @FocusState private var nameFocused: Bool
    @FocusState private var suggestionNameFocused: Bool

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var showsSuggestion: Bool {
        organizePhase == .suggestion || organizePhase == .rejecting
    }

    private var locksExistingFields: Bool {
        organizePhase == .loading || showsSuggestion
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
                    Button(action: onClose) {
                        Image(systemName: "xmark")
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
                    .accessibilityLabel("Close")

                    Spacer(minLength: DesignTokens.Spacing.sm)

                    Button("Tidy", action: beginOrganize)
                        .buttonStyle(GrabbitButtonStyle())
                        .disabled(organizePhase == .loading)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            if locksExistingFields {
                CaptureLockedProjectField(project: project, isLoading: organizePhase == .loading)
                CaptureLockedFileNameField(name: name, isLoading: organizePhase == .loading)
            } else {
                CaptureProjectField(project: $project, options: library.projectNames) {
                    nameFocused = true
                }
                CaptureFileNameField(name: $name, focus: $nameFocused, onSubmit: save)
            }

            if showsSuggestion {
                suggestionFields
                    .scaleEffect(organizePhase == .rejecting ? 0.96 : 1, anchor: .top)
                    .opacity(organizePhase == .rejecting ? 0 : 1)
            } else if organizePhase == .none {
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
        .background(DesignTokens.Color.surface.ignoresSafeArea(edges: .bottom))
        .onAppear(perform: load)
        .onDisappear { organizeTask?.cancel() }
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

    private func load() {
        let entry = library.entry(id: entryID)
        project = entry?.projectTag?.name ?? ""
        name = entry?.displayName ?? ""
        nameFocused = true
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
        guard let entry = library.entry(id: entryID),
              let image = CaptureClassifier.cgImage(for: entry) else {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                organizePhase = .none
            }
            return
        }
        let currentName = entry.displayName
        let projects = library.projectNames
        let siblings = library.siblingIndex(excluding: entryID)
        let result = await CaptureClassifier.suggest(
            image: image,
            existingProjects: projects,
            currentName: currentName,
            siblingNames: siblings
        )
        guard !Task.isCancelled else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            let suggestion = result?.suggestion
            let usable = suggestion?.hasProject == true || suggestion?.hasRename == true
            if let result, let suggestion, usable {
                suggestedName = suggestion.suggestedName ?? currentName
                suggestedProject = suggestion.suggestedProject ?? ""
                suggestedConfidence = suggestion.confidence
                suggestedFingerprint = result.fingerprint
                organizePhase = .suggestion
            } else {
                organizePhase = .none
            }
        }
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
    var onSubmit: () -> Void = {}

    private var sortedOptions: [String] {
        options.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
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
                .onSubmit(onSubmit)
                .padding(.leading, DesignTokens.Spacing.sm)
                .padding(.trailing, DesignTokens.Spacing.xs)
                .accessibilityLabel("Project")

            Rectangle()
                .fill(DesignTokens.Color.separator)
                .frame(width: 1, height: 22)
                .accessibilityHidden(true)

            Menu {
                Button("No project") { project = "" }
                if !sortedOptions.isEmpty {
                    Divider()
                }
                ForEach(sortedOptions, id: \.self) { option in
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
        .captureFieldChrome()
    }
}

struct CaptureFileNameField: View {
    @Binding var name: String
    var focus: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}

    var body: some View {
        TextField("Name", text: $name)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Color.textPrimary)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .focused(focus)
            .submitLabel(.done)
            .onSubmit(onSubmit)
            .padding(.horizontal, DesignTokens.Spacing.md)
            .captureFieldChrome()
            .accessibilityLabel("File name")
    }
}

private struct CaptureLockedProjectField: View {
    let project: String
    var isLoading: Bool

    private var label: String {
        let trimmed = project.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "No project" : trimmed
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

    private var label: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Name" : trimmed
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

            if isLoading {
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

    func body(content: Content) -> some View {
        ZStack(alignment: .bottom) {
            content
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .environment(\.identityDrawerOverlap, isPresented ? drawerHeight : 0)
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
