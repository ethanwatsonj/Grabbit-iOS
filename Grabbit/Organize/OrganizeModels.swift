//
//  OrganizeModels.swift
//  Grabbit
//
//  Portable Auto Organize models copied from the Mac app.
//

import Foundation

nonisolated struct RenameSuggestion: Equatable, Sendable {
    let suggestedName: String?
    let suggestedProject: String?
    let confidence: Double

    var hasRename: Bool {
        guard let suggestedName else { return false }
        return !suggestedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasProject: Bool {
        guard let suggestedProject else { return false }
        return !suggestedProject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct CaptureDestination: Codable, Equatable {
    enum Source: String, Codable {
        case windowMetadata
        case ocr
        case localLLM
    }

    let productFolder: String
    let subfolder: String?
    let confidence: Double
    let source: Source
}

nonisolated enum CaptureTagKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case project
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .project: return "Project"
        case .custom: return "Custom"
        }
    }

    var sortOrder: Int {
        switch self {
        case .project: return 0
        case .custom: return 1
        }
    }
}

nonisolated struct CaptureTag: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var kind: CaptureTagKind
    var name: String

    init(id: UUID = UUID(), kind: CaptureTagKind, name: String) {
        self.id = id
        self.kind = kind
        self.name = CaptureTag.normalizeName(name)
    }

    static func normalizeName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let collapsed = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return String(collapsed.prefix(80))
    }

    static func sorted(_ tags: [CaptureTag]) -> [CaptureTag] {
        tags.sorted { lhs, rhs in
            if lhs.kind.sortOrder != rhs.kind.sortOrder {
                return lhs.kind.sortOrder < rhs.kind.sortOrder
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}

struct LossyCaptureTag: Decodable {
    let tag: CaptureTag?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(UUID.self, forKey: .id)
        let name = try container.decode(String.self, forKey: .name)
        let rawKind = try container.decode(String.self, forKey: .kind)
        guard let kind = CaptureTagKind(rawValue: rawKind) else {
            tag = nil
            return
        }
        tag = CaptureTag(id: id, kind: kind, name: name)
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, name
    }
}

nonisolated enum OrganizeLabels {
    private static let weakFilenameLabels: Set<String> = [
        "extension", "extensions", "north", "west", "east", "south",
        "high", "performance", "low", "draft", "final", "copy", "new",
        "untitled", "image", "photo", "capture", "screen", "window",
        "orange", "blue", "red", "green", "yellow", "black", "white",
        "ports", "port", "point", "points", "item", "items", "row", "rows",
        "panel", "page", "section", "tab", "view", "mode",
    ]

    private static let softMediaFilenameTokens: Set<String> = [
        "photo", "image", "portrait", "picture", "screenshot", "screenshots",
    ]

    /// Filler words that describe the capture medium, not the subject — drop from filenames.
    private static let filenameNoiseTokens: Set<String> = [
        "screenshot", "screenshots", "screengrab", "screengrabbed",
    ]

    private static let genericWindowTitles: Set<String> = [
        "", "untitled", "new tab", "new window", "window", "document",
        "start page", "homepage", "recents",
    ]

    private static let chromeNavLabels: Set<String> = [
        "back", "home", "menu", "close", "cancel", "done", "next", "previous",
        "search", "share", "edit", "more", "settings", "account", "profile",
        "sign in", "log in", "login", "signin", "sign out", "logout",
        "skip", "continue", "ok", "okay", "yes", "no", "submit", "save",
        "delete", "remove", "add", "new", "open", "help", "about", "privacy",
        "terms", "filter", "sort", "view", "list", "grid", "tab", "tabs",
        "sidebar", "navigation", "nav", "introduction", "overview", "contents",
        "summary", "conclusion", "details", "general", "advanced", "preferences",
        "design", "parts", "requirements", "versions", "simulation", "materials",
        "layout", "canvas", "preview", "inspector", "layers", "assets",
        "components", "properties", "history", "comments", "prototype",
        "dashboard", "workspace", "library", "inbox", "explore", "activity",
    ]

    static let placeholderValues: Set<String> = [
        "filename", "file name", "name", "title", "suggestedname", "suggested name",
        "project", "suggestedproject", "suggested project", "folder", "product",
        "none", "null", "nil", "n/a", "na", "unknown", "untitled", "empty",
        "string", "undefined", "screenshot", "screen recording", "grabbit",
        "back", "home", "menu", "close", "cancel", "done", "next", "previous",
        "search", "share", "edit", "more", "settings", "account", "profile",
        "sign in", "log in", "login", "signin", "skip", "continue", "ok", "okay",
        "yes", "no", "introduction", "overview", "contents", "sidebar", "navigation",
        "design", "parts", "requirements", "versions", "simulation", "materials",
        "extension", "extensions",
    ]

    static func isChromeToken(_ word: String) -> Bool {
        chromeNavLabels.contains(word.lowercased())
    }

    static func isRejectedOrganizeLabel(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let lower = trimmed.lowercased()
        if genericWindowTitles.contains(lower) || chromeNavLabels.contains(lower) {
            return true
        }
        return false
    }

    static func isStrongOrganizeFilename(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard !isRejectedOrganizeLabel(trimmed) else { return false }
        return !isWeakFilenameSuggestion(trimmed)
    }

    static func sanitizedLabel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if placeholderValues.contains(trimmed.lowercased()) { return nil }
        if isRejectedOrganizeLabel(trimmed) { return nil }
        let invalid = CharacterSet(charactersIn: ":/\\")
        let cleaned = trimmed
            .components(separatedBy: invalid)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        guard !cleaned.isEmpty else { return nil }
        if placeholderValues.contains(cleaned.lowercased()) { return nil }
        if isRejectedOrganizeLabel(cleaned) { return nil }
        return String(cleaned.prefix(120))
    }

    /// Like `sanitizedLabel`, but drops capture-medium filler ("Screenshot", etc.).
    static func sanitizedFilename(_ raw: String?) -> String? {
        guard let base = sanitizedLabel(raw) else { return nil }
        let words = base.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let kept = words.filter { !filenameNoiseTokens.contains($0.lowercased()) }
        guard !kept.isEmpty else { return nil }
        return sanitizedLabel(kept.joined(separator: " "))
    }

    static func sanitizedProjectName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let invalid = CharacterSet(charactersIn: ":/\\")
        let cleaned = trimmed
            .components(separatedBy: invalid)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(120))
    }

    private static func isWeakFilenameSuggestion(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let lower = trimmed.lowercased()
        if weakFilenameLabels.contains(lower) { return true }
        if isRejectedOrganizeLabel(trimmed) { return true }

        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        if words.count < 2 { return true }

        let lowers = words.map { $0.lowercased() }
        let chromeCount = lowers.filter { chromeNavLabels.contains($0) }.count
        if chromeCount == words.count { return true }

        let descriptiveCount = lowers.filter {
            !weakFilenameLabels.contains($0)
                && !chromeNavLabels.contains($0)
                && !softMediaFilenameTokens.contains($0)
        }.count
        if descriptiveCount >= 1 { return false }
        return true
    }
}
