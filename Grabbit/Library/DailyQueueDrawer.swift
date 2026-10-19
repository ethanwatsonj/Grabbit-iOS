//
//  DailyQueueDrawer.swift
//  Grabbit
//

import Combine
import SwiftUI

/// Keeps up to `capacity` untidied captures with suggestions ready before the drawer opens.
/// Each day allows `capacity` accepts; after that the queue rests until tomorrow or `queueMore()`.
@MainActor
final class DailyQueueStore: ObservableObject {
    static let shared = DailyQueueStore()
    static let capacity = 6

    private static let dayKey = "dailyQueueDay"
    private static let acceptedKey = "dailyQueueAccepted"

    @Published var drafts: [DailyQueueDraft] = []
    @Published private(set) var acceptedToday = 0
    @Published private(set) var hasMoreCandidates = false

    private let library: LibraryStore
    private let experiments: ExperimentSettings
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var cancellables: Set<AnyCancellable> = []

    var isAllSet: Bool {
        drafts.isEmpty && acceptedToday >= Self.capacity
    }

    private init(library: LibraryStore = .shared, experiments: ExperimentSettings = .shared) {
        self.library = library
        self.experiments = experiments
        let defaults = UserDefaults.standard
        if let day = defaults.object(forKey: Self.dayKey) as? Date, Calendar.current.isDateInToday(day) {
            acceptedToday = defaults.integer(forKey: Self.acceptedKey)
        }
        library.objectWillChange
            .merge(with: experiments.$tidyMode.map { _ in })
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] in self?.sync() }
            .store(in: &cancellables)
        sync()
    }

    func accept(id: UUID) -> Bool {
        guard let draft = drafts.first(where: { $0.id == id }) else { return false }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = draft.project.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty || !project.isEmpty else { return false }
        let suggestion = RenameSuggestion(
            suggestedName: name.isEmpty ? nil : name,
            suggestedProject: project.isEmpty ? nil : project,
            confidence: draft.confidence == 0 ? 1 : draft.confidence
        )
        _ = library.apply(suggestion: suggestion, to: draft.id, fingerprint: draft.fingerprint)
        tasks.removeValue(forKey: id)?.cancel()
        drafts.removeAll { $0.id == id }
        setAcceptedToday(acceptedToday + 1)
        return true
    }

    /// Drops a draft without saving so another candidate can fill the slot.
    func deny(id: UUID) {
        guard drafts.contains(where: { $0.id == id }) else { return }
        tasks.removeValue(forKey: id)?.cancel()
        drafts.removeAll { $0.id == id }
        sync()
    }

    func queueMore() {
        setAcceptedToday(0)
        sync()
    }

    private func setAcceptedToday(_ count: Int) {
        acceptedToday = count
        UserDefaults.standard.set(Calendar.current.startOfDay(for: .now), forKey: Self.dayKey)
        UserDefaults.standard.set(count, forKey: Self.acceptedKey)
    }

    private func sync() {
        guard experiments.tidyMode == .dailyQueue else {
            tasks.values.forEach { $0.cancel() }
            tasks.removeAll()
            drafts.removeAll()
            hasMoreCandidates = false
            return
        }
        if acceptedToday > 0,
           let day = UserDefaults.standard.object(forKey: Self.dayKey) as? Date,
           !Calendar.current.isDateInToday(day) {
            setAcceptedToday(0)
        }

        let candidates = library.entries(in: nil).filter { entry in
            (entry.projectTag?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
        }
        let candidateIDs = Set(candidates.map(\.id))
        for draft in drafts where !candidateIDs.contains(draft.id) {
            tasks.removeValue(forKey: draft.id)?.cancel()
        }
        drafts.removeAll { !candidateIDs.contains($0.id) }

        let queued = Set(drafts.map(\.id))
        let waiting = candidates.filter { !queued.contains($0.id) }
        let room = max(0, Self.capacity - acceptedToday - drafts.count)
        waiting.prefix(room).forEach(enqueue)
        hasMoreCandidates = waiting.count > room
    }

    private func enqueue(_ entry: LibraryEntry) {
        let id = entry.id
        drafts.append(DailyQueueDraft(
            id: id,
            existingName: entry.displayName,
            isRecording: entry.isRecording,
            thumbnailURL: entry.thumbnailURL
        ))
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
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            let suggestion = result?.suggestion
            let usable = suggestion?.hasProject == true || suggestion?.hasRename == true
            if let result, let suggestion, usable {
                drafts[index].name = suggestion.suggestedName ?? drafts[index].existingName
                drafts[index].project = suggestion.suggestedProject ?? ""
                drafts[index].confidence = suggestion.confidence
                drafts[index].fingerprint = result.fingerprint
                drafts[index].phase = .ready
            } else {
                drafts[index].phase = .empty
            }
        }
    }
}

private enum DailyQueueLayout: String, CaseIterable, Identifiable {
    case list
    case single

    var id: String { rawValue }

    var accessibilityLabel: String {
        switch self {
        case .list: return "List"
        case .single: return "One per row"
        }
    }

    var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .single: return "square"
        }
    }
}

struct DailyQueueDrawer: View {
    @EnvironmentObject private var queue: DailyQueueStore
    var onClose: () -> Void

    @State private var contentHeight: CGFloat = 120
    @State private var layout: DailyQueueLayout = .list

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            header
            if queue.isAllSet {
                allSet
            } else {
                ScrollView {
                    Group {
                        switch layout {
                        case .list:
                            listContent
                        case .single:
                            singleContent
                        }
                    }
                    .padding(.bottom, DesignTokens.Spacing.sm)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(key: DailyQueueContentHeightKey.self, value: proxy.size.height)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(contentHeight, 520))
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.top, DesignTokens.Spacing.xl)
        .padding(.bottom, DesignTokens.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .top)
        .onPreferenceChange(DailyQueueContentHeightKey.self) { contentHeight = $0 }
        .onChange(of: layout) { _, _ in
            contentHeight = 120
        }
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
    }

    private var listContent: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            ForEach($queue.drafts) { $draft in
                DailyQueueRow(
                    draft: $draft,
                    layout: .list,
                    onAccept: { accept(id: draft.id) },
                    onDeny: { deny(id: draft.id) }
                )
            }
        }
    }

    private var singleContent: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            ForEach($queue.drafts) { $draft in
                DailyQueueRow(
                    draft: $draft,
                    layout: .single,
                    onAccept: { accept(id: draft.id) },
                    onDeny: { deny(id: draft.id) }
                )
            }
        }
    }

    private var allSet: some View {
        VStack(spacing: DesignTokens.Spacing.md) {
            Text("Daily queue all set. Come back later for more!")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if queue.hasMoreCandidates {
                Button("Queue More Now") {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) {
                        queue.queueMore()
                    }
                }
                .font(DesignTokens.Typography.font(size: 15, weight: .regular))
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DesignTokens.Spacing.lg)
    }

    private var header: some View {
        ZStack {
            Text("Daily queue")
                .font(DesignTokens.Typography.title)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 88)
                .frame(maxWidth: .infinity)

            HStack {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                Spacer(minLength: 0)
                if !queue.isAllSet {
                    layoutPicker
                }
            }
        }
    }

    private var layoutPicker: some View {
        Picker("Layout", selection: $layout) {
            ForEach(DailyQueueLayout.allCases) { option in
                Image(systemName: option.systemImage)
                    .tag(option)
                    .accessibilityLabel(option.accessibilityLabel)
            }
        }
        .pickerStyle(.segmented)
        .frame(width: 88)
        .accessibilityLabel("Daily queue layout")
    }

    private func accept(id: UUID) {
        var accepted = false
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            accepted = queue.accept(id: id)
        }
        if accepted, queue.drafts.isEmpty, !queue.isAllSet { onClose() }
    }

    private func deny(id: UUID) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            queue.deny(id: id)
        }
        if queue.drafts.isEmpty, !queue.isAllSet { onClose() }
    }
}

private struct DailyQueueRow: View {
    @Binding var draft: DailyQueueDraft
    var layout: DailyQueueLayout
    var onAccept: () -> Void
    var onDeny: () -> Void

    private var canAccept: Bool {
        draft.phase != .loading && (
            !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !draft.project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            switch layout {
            case .list:
                listHeader
            case .single:
                singleHeader
            }
            suggestions
            decisionButtons
        }
    }

    private var listHeader: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
            thumbnail(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                fileNameLabel(lineLimit: 2, font: DesignTokens.Typography.body, alignment: .leading)
                projectLabel(alignment: .leading)
            }
        }
    }

    /// One card per row. The thumbnail keeps the two-per-row cell size and sits centered in the drawer.
    private var singleHeader: some View {
        VStack(spacing: DesignTokens.Spacing.sm) {
            GeometryReader { proxy in
                let cellWidth = (proxy.size.width - DesignTokens.Spacing.md) / 2
                thumbnail(width: cellWidth, height: 120)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(height: 120)
            projectLabel(alignment: .center)
            fileNameLabel(lineLimit: 2, font: DesignTokens.Typography.body, alignment: .center)
        }
    }

    private func projectLabel(alignment: Alignment) -> some View {
        Text("No project")
            .font(DesignTokens.Typography.caption)
            .foregroundStyle(DesignTokens.Color.textSecondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    private func fileNameLabel(lineLimit: Int, font: Font, alignment: Alignment) -> some View {
        Text(draft.existingName)
            .font(font)
            .foregroundStyle(DesignTokens.Color.textPrimary)
            .lineLimit(lineLimit)
            .truncationMode(.middle)
            .multilineTextAlignment(alignment == .center ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            if draft.phase == .loading {
                suggestingField("Suggesting project")
                suggestingField("Suggesting name")
            } else {
                DailyQueueFields(project: $draft.project, name: $draft.name)
                if draft.phase == .empty {
                    Text("No suggestions")
                        .font(DesignTokens.Typography.font(size: 13))
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var decisionButtons: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Spacer(minLength: 0)
            decisionButton(
                systemName: "checkmark",
                label: "Save suggestion for \(draft.existingName)",
                action: onAccept
            )
            .disabled(!canAccept)
            decisionButton(
                systemName: "xmark",
                label: "Dismiss suggestion for \(draft.existingName)",
                action: onDeny
            )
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

    private func thumbnail(width: CGFloat, height: CGFloat) -> some View {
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
        .frame(width: width, height: height)
        .clipShape(shape)
        .accessibilityHidden(true)
    }

    private func suggestingField(_ label: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            CursorStyleShimmerText(
                text: label,
                font: DesignTokens.Typography.body,
                lineLimit: 1,
                truncationMode: .tail,
                voiceOverLabel: label
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            RabbitHopLoader(size: .compact)
                .foregroundStyle(DesignTokens.Color.textSecondary)
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .captureFieldChrome()
    }
}

private struct DailyQueueFields: View {
    @Binding var project: String
    @Binding var name: String
    @EnvironmentObject private var library: LibraryStore
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            CaptureProjectField(project: $project, options: library.projectNames) {
                nameFocused = true
            }
            CaptureFileNameField(name: $name, focus: $nameFocused)
        }
    }
}

struct DailyQueueDraft: Identifiable {
    enum Phase: Equatable {
        case loading
        case ready
        case empty
    }

    let id: UUID
    var existingName: String
    var isRecording: Bool
    var thumbnailURL: URL?
    var name = ""
    var project = ""
    var confidence = 0.0
    var fingerprint = ""
    var phase: Phase = .loading
}

private struct DailyQueueContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
