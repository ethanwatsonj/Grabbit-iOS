//
//  CaptureDestinationMappingCache.swift
//  Grabbit
//
//  Confirmed OCR fingerprint → project mappings. iOS has no window signatures.
//

import Foundation

final class CaptureDestinationMappingCache {
    static let shared = CaptureDestinationMappingCache()

    private struct StoredMapping: Codable {
        let fingerprint: String
        let suggestedName: String?
        let productFolder: String
        let subfolder: String?
        let confidence: Double
        let source: CaptureDestination.Source
    }

    private var mappings: [String: StoredMapping] = [:]

    private init() {
        loadFromDisk()
    }

    func suggestion(for fingerprint: String) -> RenameSuggestion? {
        let key = Self.normalize(fingerprint)
        guard !key.isEmpty, let stored = mappings[key] else { return nil }
        guard stored.confidence >= 0.5 else { return nil }
        return RenameSuggestion(
            suggestedName: stored.suggestedName,
            suggestedProject: stored.productFolder,
            confidence: stored.confidence
        )
    }

    func confirm(fingerprint: String, suggestion: RenameSuggestion, source: CaptureDestination.Source) {
        let key = Self.normalize(fingerprint)
        guard !key.isEmpty, suggestion.hasProject, let project = suggestion.suggestedProject else { return }
        mappings[key] = StoredMapping(
            fingerprint: key,
            suggestedName: suggestion.suggestedName,
            productFolder: project,
            subfolder: nil,
            confidence: suggestion.confidence,
            source: source
        )
        persist()
    }

    func renameProductFolder(from oldName: String, to newName: String) {
        var didChange = false
        for (key, destination) in mappings {
            guard destination.productFolder.caseInsensitiveCompare(oldName) == .orderedSame else { continue }
            mappings[key] = StoredMapping(
                fingerprint: destination.fingerprint,
                suggestedName: destination.suggestedName,
                productFolder: newName,
                subfolder: destination.subfolder,
                confidence: destination.confidence,
                source: destination.source
            )
            didChange = true
        }
        if didChange { persist() }
    }

    func removeProductFolder(_ name: String) {
        let before = mappings.count
        mappings = mappings.filter { $0.value.productFolder.caseInsensitiveCompare(name) != .orderedSame }
        if mappings.count != before { persist() }
    }

    nonisolated static func fingerprint(from ocrText: String) -> String {
        let compact = ocrText
            .lowercased()
            .filter { $0.isLetter || $0.isNumber || $0.isWhitespace }
        return String(compact.prefix(240))
    }

    private static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: AppGroupInbox.mappingsURL),
              let stored = try? JSONDecoder().decode([StoredMapping].self, from: data) else {
            return
        }
        mappings = Dictionary(uniqueKeysWithValues: stored.map { ($0.fingerprint, $0) })
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(Array(mappings.values)) else { return }
        try? data.write(to: AppGroupInbox.mappingsURL, options: .atomic)
    }
}
