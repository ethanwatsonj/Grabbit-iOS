//
//  ExperimentSettings.swift
//  Grabbit
//

import SwiftUI

enum LibraryLayout: String, CaseIterable, Identifiable {
    case grid
    case list
    case projects

    var id: String { rawValue }

    var settingsLabel: String {
        switch self {
        case .grid: return "Grid"
        case .list: return "List"
        case .projects: return "Projects"
        }
    }
}

enum LibraryHeaderStyle: String, CaseIterable, Identifiable {
    case solid
    case glass

    var id: String { rawValue }

    var settingsLabel: String {
        switch self {
        case .solid: return "Solid"
        case .glass: return "Glass"
        }
    }
}

enum TidyMode: String, CaseIterable, Identifiable {
    case manual
    case autoDrawer
    case perField

    var id: String { rawValue }

    var settingsLabel: String {
        switch self {
        case .manual: return "Manual button"
        case .autoDrawer: return "Automatic suggestions"
        case .perField: return "Per field"
        }
    }
}

/// How multi-capture tidy works in the library. Independent of single-capture `TidyMode`.
enum MultiTidyMode: String, CaseIterable, Identifiable {
    case bulkSelect
    case tidySuggestions

    var id: String { rawValue }

    var settingsLabel: String {
        switch self {
        case .bulkSelect: return "Bulk select"
        case .tidySuggestions: return "Tidy Suggestions"
        }
    }
}

@MainActor
final class ExperimentSettings: ObservableObject {
    static let shared = ExperimentSettings()

    private static let tidyModeKey = "experimentTidyMode"
    private static let multiTidyModeKey = "experimentMultiTidyMode"
    private static let libraryHeaderStyleKey = "experimentLibraryHeaderStyle"
    private static let libraryLayoutKey = "experimentLibraryLayout"
    /// Legacy `TidyMode` case before multi tidy was split out.
    private static let legacyDailyQueueRaw = "dailyQueue"

    @Published var tidyMode: TidyMode {
        didSet {
            UserDefaults.standard.set(tidyMode.rawValue, forKey: Self.tidyModeKey)
        }
    }

    @Published var multiTidyMode: MultiTidyMode {
        didSet {
            UserDefaults.standard.set(multiTidyMode.rawValue, forKey: Self.multiTidyModeKey)
        }
    }

    @Published var libraryHeaderStyle: LibraryHeaderStyle {
        didSet {
            UserDefaults.standard.set(libraryHeaderStyle.rawValue, forKey: Self.libraryHeaderStyleKey)
        }
    }

    @Published var libraryLayout: LibraryLayout {
        didSet {
            UserDefaults.standard.set(libraryLayout.rawValue, forKey: Self.libraryLayoutKey)
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        let tidyRaw = defaults.string(forKey: Self.tidyModeKey)
        let migratedFromDailyQueue = tidyRaw == Self.legacyDailyQueueRaw

        if migratedFromDailyQueue {
            tidyMode = .manual
            defaults.set(TidyMode.manual.rawValue, forKey: Self.tidyModeKey)
        } else {
            tidyMode = TidyMode(rawValue: tidyRaw ?? "") ?? .manual
        }

        if let multiRaw = defaults.string(forKey: Self.multiTidyModeKey),
           let saved = MultiTidyMode(rawValue: multiRaw) {
            multiTidyMode = saved
        } else if migratedFromDailyQueue {
            multiTidyMode = .tidySuggestions
            defaults.set(MultiTidyMode.tidySuggestions.rawValue, forKey: Self.multiTidyModeKey)
        } else {
            multiTidyMode = .bulkSelect
        }

        let header = defaults.string(forKey: Self.libraryHeaderStyleKey)
        libraryHeaderStyle = LibraryHeaderStyle(rawValue: header ?? "") ?? .solid
        let layout = defaults.string(forKey: Self.libraryLayoutKey)
        libraryLayout = LibraryLayout(rawValue: layout ?? "") ?? .grid
    }
}

/// Project and name suggestion preloaded when an annotation screen opens (per-field and automatic).
@MainActor
final class PerFieldSuggestionStore: ObservableObject {
    static let shared = PerFieldSuggestionStore()

    struct Outcome: Equatable {
        let entryID: UUID
        let name: String
        let project: String
        let confidence: Double
        let fingerprint: String
    }

    @Published private(set) var outcome: Outcome?
    @Published private var preparingID: UUID?
    private var task: Task<Void, Never>?

    func isPreparing(_ entryID: UUID) -> Bool {
        preparingID == entryID
    }

    /// Modes that warm suggestions as soon as annotation opens, before Edit details.
    private static var preloadsOnAnnotationOpen: Set<TidyMode> { [.perField, .autoDrawer] }

    func prepare(entryID: UUID, library: LibraryStore) {
        guard Self.preloadsOnAnnotationOpen.contains(ExperimentSettings.shared.tidyMode) else { return }
        if preparingID == entryID { return }
        if outcome?.entryID == entryID { return }
        task?.cancel()
        outcome = nil
        preparingID = entryID

        guard let entry = library.entry(id: entryID),
              let image = CaptureClassifier.cgImage(for: entry) else {
            preparingID = nil
            outcome = Outcome(entryID: entryID, name: "", project: "", confidence: 0, fingerprint: "")
            return
        }
        let currentName = entry.displayName
        let projects = library.projectNames
        let siblings = library.siblingIndex(excluding: entryID)
        task = Task {
            let result = await CaptureClassifier.suggest(
                image: image,
                existingProjects: projects,
                currentName: currentName,
                siblingNames: siblings
            )
            guard !Task.isCancelled, preparingID == entryID else { return }
            preparingID = nil
            if let result {
                let suggestion = result.suggestion
                outcome = Outcome(
                    entryID: entryID,
                    name: suggestion.hasRename ? (suggestion.suggestedName ?? "") : "",
                    project: suggestion.hasProject ? (suggestion.suggestedProject ?? "") : "",
                    confidence: suggestion.confidence,
                    fingerprint: result.fingerprint
                )
            } else {
                outcome = Outcome(entryID: entryID, name: "", project: "", confidence: 0, fingerprint: "")
            }
        }
    }
}
