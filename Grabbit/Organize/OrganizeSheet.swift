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
    @State private var editor: DraftEditor?

    private var pendingCount: Int {
        drafts.filter { $0.phase == .suggestion }.count
    }

    private var showsCaptionGrid: Bool { drafts.count >= 2 }

    private var gridColumns: [GridItem] {
        [
            GridItem(.flexible(minimum: 0), spacing: DesignTokens.Spacing.md, alignment: .top),
            GridItem(.flexible(minimum: 0), spacing: DesignTokens.Spacing.md, alignment: .top),
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if showsCaptionGrid {
                        captionGrid
                    } else {
                        listContent
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.lg)
                .padding(.vertical, DesignTokens.Spacing.md)
                .padding(.bottom, pendingCount > 1 ? 72 : 0)
            }
            .background(DesignTokens.Color.background)
            .navigationTitle("Tidy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DesignTokens.Color.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
            .sheet(item: $editor) { editor in
                OrganizeDraftEditor(draft: draftBinding(id: editor.id), options: library.projectNames)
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
        .background(DesignTokens.Color.background)
        .presentationBackground(DesignTokens.Color.background)
    }

    private var bulkBar: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Button("Dismiss All") { dismissAllSuggestions() }
                .buttonStyle(GrabbitButtonStyle(fillsWidth: true))
            Button("Accept All") { acceptAll() }
                .buttonStyle(GrabbitButtonStyle(prominent: true, fillsWidth: true))
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .frame(maxWidth: .infinity)
        .background(DesignTokens.Color.background)
    }

    private var listContent: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            ForEach($drafts) { $draft in
                organizeCard(draft: $draft)
            }
        }
    }

    private var captionGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: DesignTokens.Spacing.lg) {
            ForEach(drafts) { draft in
                captionCard(draft)
            }
        }
    }

    private func draftBinding(id: UUID) -> Binding<OrganizeDraft> {
        Binding(
            get: {
                drafts.first(where: { $0.id == id })
                    ?? OrganizeDraft(id: id, originalName: "", originalProject: "", isRecording: false, thumbnailURL: nil)
            },
            set: { updated in
                guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
                drafts[index] = updated
            }
        )
    }

    private func organizeCard(draft: Binding<OrganizeDraft>) -> some View {
        let phase = draft.wrappedValue.phase
        let showsSuggestion = phase == .suggestion || phase == .rejecting
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
                organizeThumbnail(for: draft.wrappedValue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.wrappedValue.originalProject)
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                        .lineLimit(1)
                    Text(draft.wrappedValue.originalName)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if phase == .loading {
                    RabbitHopLoader(size: .compact)
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                        .accessibilityLabel("Tidying")
                }
            }

            if phase == .loading {
                suggestingLines
            } else if showsSuggestion {
                suggestionRow(draft: draft)
                    .scaleEffect(phase == .rejecting ? 0.96 : 1, anchor: .top)
                    .opacity(phase == .rejecting ? 0 : 1)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if phase == .none {
                Text("No suggestions — set Project manually, or try Tidy again.")
                    .font(DesignTokens.Typography.font(size: 13))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: showsSuggestion)
    }

    private func captionCard(_ draft: OrganizeDraft) -> some View {
        let showsDecision = draft.phase == .suggestion || draft.phase == .rejecting
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Button {
                editor = DraftEditor(id: draft.id)
            } label: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                    captionImage(for: draft)
                    Text("\(draft.originalProject) · \(draft.originalName)")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit \(draft.originalName)")

            HStack(alignment: .center, spacing: DesignTokens.Spacing.xs) {
                captionSuggestion(draft)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        editor = DraftEditor(id: draft.id)
                    }
                if showsDecision {
                    decisionButton(systemName: "checkmark", label: "Accept rename and project", compact: true) {
                        accept(draft)
                    }
                    decisionButton(systemName: "xmark", label: "Dismiss suggestion", compact: true) {
                        deny(draft.id)
                    }
                }
            }
            .opacity(draft.phase == .rejecting ? 0 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func captionSuggestion(_ draft: OrganizeDraft) -> some View {
        if draft.phase == .loading {
            CursorStyleShimmerText(
                text: "Suggesting",
                font: DesignTokens.Typography.label,
                lineLimit: 1,
                truncationMode: .tail,
                voiceOverLabel: "Suggesting"
            )
        } else if draft.phase == .none {
            Text("No suggestions")
                .font(DesignTokens.Typography.label)
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .lineLimit(1)
        } else {
            Text("\(shownProject(draft)) · \(shownName(draft))")
                .font(DesignTokens.Typography.label)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func captionImage(for draft: OrganizeDraft) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
        let uiImage = draft.thumbnailURL.flatMap { UIImage(contentsOfFile: $0.path) }
        let widthOverHeight: CGFloat = {
            guard let uiImage, uiImage.size.height > 0 else { return 1 }
            return uiImage.size.width / uiImage.size.height
        }()
        let aspect = max(widthOverHeight, 0.8)
        return ZStack {
            shape.fill(DesignTokens.Color.separator)
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFit()
            } else {
                Image(systemName: draft.isRecording ? "video" : "photo")
                    .foregroundStyle(DesignTokens.Color.textSecondary)
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .accessibilityHidden(true)
    }

    private func shownProject(_ draft: OrganizeDraft) -> String {
        let project = draft.project.trimmingCharacters(in: .whitespacesAndNewlines)
        return project.isEmpty ? "No project" : project
    }

    private func shownName(_ draft: OrganizeDraft) -> String {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? draft.originalName : name
    }

    private var suggestingLines: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                CursorStyleShimmerText(
                    text: "Suggesting project",
                    font: DesignTokens.Typography.font(size: 15),
                    lineLimit: 1,
                    truncationMode: .tail,
                    voiceOverLabel: "Suggesting project"
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                RabbitHopLoader(size: .compact)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .accessibilityLabel("Tidying")
            }
            CursorStyleShimmerText(
                text: "Suggesting name",
                font: DesignTokens.Typography.font(size: 15),
                lineLimit: 1,
                truncationMode: .tail,
                voiceOverLabel: "Suggesting name"
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func organizeThumbnail(for draft: OrganizeDraft) -> some View {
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
        .frame(width: 72, height: 72)
        .clipShape(shape)
        .accessibilityHidden(true)
    }

    private func suggestionRow(draft: Binding<OrganizeDraft>) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            OrganizeIdentityFields(
                project: draft.project,
                name: draft.name,
                options: library.projectNames
            )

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

    private func decisionButton(systemName: String, label: String, compact: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: compact ? 11 : 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .frame(width: compact ? 28 : 36, height: compact ? 28 : 36)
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
                originalProject: entry?.projectTag?.name ?? "None",
                isRecording: entry?.isRecording ?? false,
                thumbnailURL: entry?.thumbnailURL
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
        if editor?.id == id { editor = nil }
        if entryIDs.count == 1 {
            dismiss()
            return
        }
        drafts.removeAll { $0.id == id }
        if drafts.isEmpty { dismiss() }
    }
}

private struct DraftEditor: Identifiable {
    let id: UUID
}

private struct OrganizeDraftEditor: View {
    @Binding var draft: OrganizeDraft
    var options: [String]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                OrganizeIdentityFields(project: $draft.project, name: $draft.name, options: options)
                    .padding(DesignTokens.Spacing.lg)
            }
            .background(DesignTokens.Color.background)
            .navigationTitle(draft.originalName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(DesignTokens.Color.background)
    }
}

private struct OrganizeIdentityFields: View {
    @Binding var project: String
    @Binding var name: String
    var options: [String]
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            CaptureProjectField(project: $project, options: options) {
                nameFocused = true
            }
            CaptureFileNameField(name: $name, focus: $nameFocused)
        }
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
    var isRecording: Bool
    var thumbnailURL: URL?
    var name = ""
    var project = ""
    var confidence = 0.0
    var fingerprint = ""
    var phase: Phase = .loading
}
