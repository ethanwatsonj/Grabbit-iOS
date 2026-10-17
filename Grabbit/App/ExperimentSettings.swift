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

enum ImageToolbarMode: String, CaseIterable, Identifiable {
    case activate
    case drag

    var id: String { rawValue }

    var settingsLabel: String {
        switch self {
        case .activate: return "Tap to use tool"
        case .drag: return "Drag onto image"
        }
    }
}

enum TidyMode: String, CaseIterable, Identifiable {
    case manual
    case dailyQueue
    case autoDrawer
    case perField

    var id: String { rawValue }

    var settingsLabel: String {
        switch self {
        case .manual: return "Manual button"
        case .dailyQueue: return "Daily queue"
        case .autoDrawer: return "Automatic suggestions"
        case .perField: return "Per field"
        }
    }
}

@MainActor
final class ExperimentSettings: ObservableObject {
    static let shared = ExperimentSettings()

    private static let tidyModeKey = "experimentTidyMode"
    private static let libraryHeaderStyleKey = "experimentLibraryHeaderStyle"
    private static let libraryLayoutKey = "experimentLibraryLayout"
    private static let imageToolbarModeKey = "experimentImageToolbarMode"

    @Published var tidyMode: TidyMode {
        didSet {
            UserDefaults.standard.set(tidyMode.rawValue, forKey: Self.tidyModeKey)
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

    @Published var imageToolbarMode: ImageToolbarMode {
        didSet {
            UserDefaults.standard.set(imageToolbarMode.rawValue, forKey: Self.imageToolbarModeKey)
        }
    }

    private init() {
        let raw = UserDefaults.standard.string(forKey: Self.tidyModeKey)
        tidyMode = TidyMode(rawValue: raw ?? "") ?? .manual
        let header = UserDefaults.standard.string(forKey: Self.libraryHeaderStyleKey)
        libraryHeaderStyle = LibraryHeaderStyle(rawValue: header ?? "") ?? .solid
        let layout = UserDefaults.standard.string(forKey: Self.libraryLayoutKey)
        libraryLayout = LibraryLayout(rawValue: layout ?? "") ?? .grid
        let toolbar = UserDefaults.standard.string(forKey: Self.imageToolbarModeKey)
        imageToolbarMode = ImageToolbarMode(rawValue: toolbar ?? "") ?? .activate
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
