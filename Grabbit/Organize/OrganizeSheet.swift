//
//  OrganizeSheet.swift
//  Grabbit
//
//  Auto Organize chrome matched to the Mac library: hop loader, shimmering
//  path, then a suggestion row with confirm and deny.
//

import SwiftUI

struct OrganizeSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let entryIDs: [UUID]

    init(entryID: UUID) {
        entryIDs = [entryID]
    }

    init(entryIDs: [UUID]) {
        self.entryIDs = entryIDs
    }

    @State private var drafts: [OrganizeDraft] = []

    private var pendingCount: Int {
        drafts.filter { $0.phase == .suggestion }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                    ForEach($drafts) { $draft in
                        organizeCard(draft: $draft)
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.lg)
                .padding(.vertical, DesignTokens.Spacing.md)
                .padding(.bottom, pendingCount > 1 ? 72 : 0)
            }
            .background(DesignTokens.Color.background)
            .navigationTitle("Auto Organize")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if pendingCount > 1 {
                    bulkBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.22), value: pendingCount > 1)
            .task { await load() }
        }
    }

    private var bulkBar: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Button("Accept All") { acceptAll() }
                .buttonStyle(GrabbitButtonStyle(prominent: true))
            Button("Dismiss All") { dismissAllSuggestions() }
                .buttonStyle(GrabbitButtonStyle())
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
    }

    private func organizeCard(draft: Binding<OrganizeDraft>) -> some View {
        let phase = draft.wrappedValue.phase
        let showsSuggestion = phase == .suggestion || phase == .rejecting
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
                CursorStyleShimmerText(
                    text: draft.wrappedValue.pathLabel,
                    isShimmering: phase == .loading,
                    font: DesignTokens.Typography.font(size: 15),
                    idleColor: showsSuggestion ? DesignTokens.Color.textSecondary : DesignTokens.Color.textPrimary,
                    voiceOverLabel: "\(draft.wrappedValue.pathLabel), auto-organizing"
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                if phase == .loading {
                    RabbitHopLoader(size: .compact)
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                        .accessibilityLabel("Auto-organizing")
                }
            }

            if showsSuggestion {
                suggestionRow(draft: draft)
                    .scaleEffect(phase == .rejecting ? 0.96 : 1, anchor: .top)
                    .opacity(phase == .rejecting ? 0 : 1)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if phase == .none {
                Text("No suggestions — set Project manually, or try Auto Organize again.")
                    .font(DesignTokens.Typography.font(size: 13))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: showsSuggestion)
    }

    private func suggestionRow(draft: Binding<OrganizeDraft>) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
                projectCombo(draft: draft)

                Text("/")
                    .font(DesignTokens.Typography.font(size: 15))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .accessibilityHidden(true)
            }

            TextField("Filename", text: draft.name)
                .font(DesignTokens.Typography.font(size: 16, weight: .medium))
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .padding(.horizontal, DesignTokens.Spacing.md)
                .frame(height: 40)
                .background(DesignTokens.Color.field, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))

            HStack(spacing: DesignTokens.Spacing.sm) {
                Text("Suggesting")
                    .font(DesignTokens.Typography.font(size: 13))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                Spacer(minLength: 0)
                decisionButton(systemName: "checkmark", label: "Accept rename and project") {
                    accept(draft.wrappedValue)
                }
                decisionButton(systemName: "xmark", label: "Dismiss suggestion") {
                    deny(draft.wrappedValue.id)
                }
            }
        }
    }

    /// Typed project name with a chevron list of existing folders — same combo as the Mac library.
    private func projectCombo(draft: Binding<OrganizeDraft>) -> some View {
        let options = library.projectNames.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        return HStack(spacing: 0) {
            Image(systemName: "folder.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .padding(.leading, DesignTokens.Spacing.md)
                .accessibilityHidden(true)

            TextField("None", text: draft.project)
                .font(DesignTokens.Typography.font(size: 15, weight: .medium))
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(.leading, DesignTokens.Spacing.sm)
                .padding(.trailing, DesignTokens.Spacing.xs)
                .accessibilityLabel("Project")

            Rectangle()
                .fill(DesignTokens.Color.separator)
                .frame(width: 1, height: 18)
                .accessibilityHidden(true)

            Menu {
                Button("None") { draft.wrappedValue.project = "" }
                if !options.isEmpty {
                    Divider()
                }
                ForEach(options, id: \.self) { name in
                    Button(name) { draft.wrappedValue.project = name }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Choose project folder")
        }
        .frame(maxWidth: .infinity)
        .frame(height: 36)
        .background(DesignTokens.Color.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                .strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
        }
    }

    private func decisionButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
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

    private func load() async {
        drafts = entryIDs.map { id in
            let entry = library.entry(id: id)
            return OrganizeDraft(
                id: id,
                originalName: entry?.displayName ?? "Capture",
                originalProject: entry?.projectTag?.name ?? "None"
            )
        }
        let jobs: [OrganizeJob] = entryIDs.compactMap { id in
            guard let entry = library.entry(id: id), let image = CaptureClassifier.cgImage(for: entry) else {
                return nil
            }
            return OrganizeJob(
                id: id,
                image: image,
                currentName: entry.displayName,
                existingProjects: library.projectNames,
                siblingNames: library.siblingIndex(excluding: id)
            )
        }
        await withTaskGroup(of: (UUID, (suggestion: RenameSuggestion, fingerprint: String)?).self) { group in
            for job in jobs {
                group.addTask {
                    let result = await CaptureClassifier.suggest(
                        image: job.image,
                        existingProjects: job.existingProjects,
                        currentName: job.currentName,
                        siblingNames: job.siblingNames
                    )
                    return (job.id, result)
                }
            }
            for await (id, result) in group {
                guard let index = drafts.firstIndex(where: { $0.id == id }) else { continue }
                withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                    let suggestion = result?.suggestion
                    let usable = suggestion?.hasProject == true || suggestion?.hasRename == true
                    if let result, let suggestion, usable {
                        drafts[index].name = suggestion.suggestedName ?? drafts[index].originalName
                        drafts[index].project = suggestion.suggestedProject ?? ""
                        drafts[index].confidence = suggestion.confidence
                        drafts[index].fingerprint = result.fingerprint
                        drafts[index].phase = .suggestion
                    } else {
                        drafts[index].phase = .none
                    }
                }
            }
        }
        let started = Set(jobs.map(\.id))
        for index in drafts.indices where drafts[index].phase == .loading && !started.contains(drafts[index].id) {
            drafts[index].phase = .none
        }
    }

    private func accept(_ draft: OrganizeDraft) {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = draft.project.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty || !project.isEmpty else { return }
        let suggestion = RenameSuggestion(
            suggestedName: name.isEmpty ? nil : name,
            suggestedProject: project.isEmpty ? nil : project,
            confidence: draft.confidence == 0 ? 1 : draft.confidence
        )
        _ = library.apply(suggestion: suggestion, to: draft.id, fingerprint: draft.fingerprint)
        finish(id: draft.id)
    }

    private func acceptAll() {
        let pending = drafts.filter { $0.phase == .suggestion }
        for draft in pending {
            accept(draft)
        }
    }

    private func deny(_ id: UUID) {
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.easeOut(duration: 0.28)) {
            drafts[index].phase = .rejecting
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            finish(id: id)
        }
    }

    private func dismissAllSuggestions() {
        let ids = drafts.filter { $0.phase == .suggestion }.map(\.id)
        for id in ids { deny(id) }
    }

    private func finish(id: UUID) {
        if entryIDs.count == 1 {
            dismiss()
            return
        }
        drafts.removeAll { $0.id == id }
        if drafts.isEmpty { dismiss() }
    }
}

private struct OrganizeJob: Sendable {
    let id: UUID
    let image: CGImage
    let currentName: String
    let existingProjects: [String]
    let siblingNames: [String: [String]]
}

private struct OrganizeDraft: Identifiable {
    enum Phase: Equatable {
        case loading
        case suggestion
        case rejecting
        case none
    }

    let id: UUID
    var originalName: String
    var originalProject: String
    var name = ""
    var project = ""
    var confidence = 0.0
    var fingerprint = ""
    var phase: Phase = .loading

    var pathLabel: String {
        "\(originalProject) / \(originalName)"
    }
}
