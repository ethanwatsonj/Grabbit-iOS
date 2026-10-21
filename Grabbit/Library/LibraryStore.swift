//
//  LibraryStore.swift
//  Grabbit
//
//  Manifest of captures under the shared Captures folder.
//

import AVFoundation
import Foundation
import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

nonisolated struct LibraryEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    var createdAt: Date
    var kind: Kind
    var relativePath: String
    var thumbnailRelativePath: String?
    var customName: String?
    var tags: [CaptureTag]
    var photoAssetID: String?
    var originalRelativePath: String?

    nonisolated enum Kind: String, Codable, Sendable {
        case screenshot
        case recording
    }

    var isRecording: Bool { kind == .recording }

    var projectTag: CaptureTag? {
        tags.first { $0.kind == .project }
    }

    var displayName: String {
        if let customName, !customName.isEmpty { return customName }
        return URL(fileURLWithPath: relativePath).deletingPathExtension().lastPathComponent
    }

    /// No project, or still using an auto-generated capture name (never tidied/renamed).
    var needsTidying: Bool {
        let noProject = (projectTag?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
        return noProject || Self.isDefaultCaptureName(displayName)
    }

    /// `Grabbit` / `Screenshot` timestamp names from import (optional ` 2` uniqueness suffix).
    private static func isDefaultCaptureName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return trimmed.range(
            of: #"^(Grabbit|Screenshot) \d{4}-\d{2}-\d{2} \d{2}-\d{2}-\d{2}( \d+)?$"#,
            options: .regularExpression
        ) != nil
    }

    var fileURL: URL {
        AppGroupInbox.capturesRoot.appendingPathComponent(relativePath)
    }

    var thumbnailURL: URL? {
        guard let thumbnailRelativePath else { return nil }
        return AppGroupInbox.capturesRoot.appendingPathComponent(thumbnailRelativePath)
    }

    var originalURL: URL? {
        guard let originalRelativePath else { return nil }
        return AppGroupInbox.capturesRoot.appendingPathComponent(originalRelativePath)
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var entries: [LibraryEntry] = []
    @Published private(set) var attachedFolderName: String? = AttachedLibraryFolder.displayName
    @Published private(set) var attachedFolderStatus = ""
    @Published private(set) var isRefreshingAttachedFolder = false
    @Published private(set) var showPhotoScreenshots = PhotoScreenshotAlbum.isEnabled
    @Published private(set) var photoScreenshotsStatus = ""
    @Published private(set) var isRefreshingPhotoScreenshots = false
    @Published private(set) var projectCatalogRevision = 0

    private var attachedRefreshInFlight = false
    private var attachedRefreshGeneration = 0
    private var photoRefreshInFlight = false
    private var photoRefreshGeneration = 0
    private var thumbnailJobs: Set<UUID> = []

    private struct StoredCapture: Codable {
        var id: UUID
        var createdAt: Date
        var kind: LibraryEntry.Kind
        var path: String
        var thumbnailPath: String?
        var customName: String?
        var tags: [CaptureTag]
        var photoAssetID: String?
        var originalPath: String?

        init(entry: LibraryEntry) {
            id = entry.id
            createdAt = entry.createdAt
            kind = entry.kind
            path = entry.relativePath
            thumbnailPath = entry.thumbnailRelativePath
            customName = entry.customName
            tags = entry.tags
            photoAssetID = entry.photoAssetID
            originalPath = entry.originalRelativePath
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            createdAt = try container.decode(Date.self, forKey: .createdAt)
            kind = try container.decode(LibraryEntry.Kind.self, forKey: .kind)
            path = try container.decode(String.self, forKey: .path)
            thumbnailPath = try container.decodeIfPresent(String.self, forKey: .thumbnailPath)
            customName = try container.decodeIfPresent(String.self, forKey: .customName)
            tags = try container.decodeIfPresent([LossyCaptureTag].self, forKey: .tags)?.compactMap(\.tag) ?? []
            photoAssetID = try container.decodeIfPresent(String.self, forKey: .photoAssetID)
            originalPath = try container.decodeIfPresent(String.self, forKey: .originalPath)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(createdAt, forKey: .createdAt)
            try container.encode(kind, forKey: .kind)
            try container.encode(path, forKey: .path)
            try container.encodeIfPresent(thumbnailPath, forKey: .thumbnailPath)
            try container.encodeIfPresent(customName, forKey: .customName)
            try container.encode(tags, forKey: .tags)
            try container.encodeIfPresent(photoAssetID, forKey: .photoAssetID)
            try container.encodeIfPresent(originalPath, forKey: .originalPath)
        }

        private enum CodingKeys: String, CodingKey {
            case id, createdAt, kind, path, thumbnailPath, customName, tags, photoAssetID, originalPath
        }
    }

    private var stored: [StoredCapture] = []

    private init() {
        AppGroupInbox.prepareDirectories()
        load()
        ingestInbox()
        reconcileWithDisk()
        backfillVideoThumbnails()
        upgradeSoftThumbnails()
        refreshAttachedFolder()
        if showPhotoScreenshots {
            refreshPhotoScreenshots()
        }
    }

    func reload() {
        load()
        ingestInbox()
        reconcileWithDisk()
        backfillVideoThumbnails()
        upgradeSoftThumbnails()
        refreshAttachedFolder()
        if showPhotoScreenshots {
            refreshPhotoScreenshots()
        }
    }

    func setShowPhotoScreenshots(_ enabled: Bool) {
        showPhotoScreenshots = enabled
        PhotoScreenshotAlbum.setEnabled(enabled)
        photoScreenshotsStatus = ""
        guard enabled else { return }
        Task {
            let status = await PhotoScreenshotAlbum.requestAccess()
            guard showPhotoScreenshots else { return }
            guard status == .authorized || status == .limited else {
                showPhotoScreenshots = false
                PhotoScreenshotAlbum.setEnabled(false)
                photoScreenshotsStatus = "Allow photo access in Settings to show screenshots."
                return
            }
            refreshPhotoScreenshots()
        }
    }

    func refreshPhotoScreenshots() {
        guard showPhotoScreenshots, !photoRefreshInFlight else { return }
        photoRefreshInFlight = true
        isRefreshingPhotoScreenshots = true
        photoRefreshGeneration += 1
        let generation = photoRefreshGeneration
        Task {
            let report = await PhotoScreenshotAlbum.importNewShots()
            guard generation == photoRefreshGeneration else { return }
            registerPhotoScreenshots(report.files)
            if report.opened {
                let limited = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited
                photoScreenshotsStatus = limited
                    ? "Limited photo access. Only screenshots you selected can be imported. \(report.summary)"
                    : report.summary
            }
            photoRefreshInFlight = false
            isRefreshingPhotoScreenshots = false
        }
    }

    func refreshAttachedFolder() {
        guard !attachedRefreshInFlight else { return }
        guard AttachedLibraryFolder.isAttached else {
            attachedFolderName = nil
            return
        }
        attachedFolderName = AttachedLibraryFolder.displayName
        attachedRefreshInFlight = true
        isRefreshingAttachedFolder = true
        attachedRefreshGeneration += 1
        let generation = attachedRefreshGeneration
        Task {
            let report = await AttachedLibraryFolder.importNewFiles()
            guard generation == attachedRefreshGeneration else { return }
            registerImportedFiles(report.files)
            guard generation == attachedRefreshGeneration else { return }
            await AttachedLibraryFolder.mirrorLocalProjects()
            guard generation == attachedRefreshGeneration else { return }
            attachedFolderName = report.folderName ?? AttachedLibraryFolder.displayName
            attachedFolderStatus = report.summary
            attachedRefreshInFlight = false
            isRefreshingAttachedFolder = false
        }
    }

    func detachAttachedFolder() {
        attachedRefreshGeneration += 1
        attachedRefreshInFlight = false
        AttachedLibraryFolder.detach()
        attachedFolderName = nil
        attachedFolderStatus = "Folder detached. Existing captures stay in the library."
        isRefreshingAttachedFolder = false
    }

    @discardableResult
    func createProject(named rawName: String) -> String? {
        guard let cleaned = OrganizeLabels.sanitizedProjectName(rawName) else { return nil }
        let project = CaptureTag.normalizeName(cleaned)
        guard !project.isEmpty else { return nil }
        if project.caseInsensitiveCompare("Inbox") == .orderedSame
            || project.caseInsensitiveCompare("Thumbnails") == .orderedSame {
            return nil
        }
        let directory = AppGroupInbox.capturesRoot.appendingPathComponent(project, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        AttachedLibraryFolder.publishProject(named: project)
        projectCatalogRevision += 1
        return project
    }

    var projectNames: [String] {
        _ = projectCatalogRevision
        var names = Set<String>()
        let root = AppGroupInbox.capturesRoot
        if let children = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in children {
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                guard isDirectory else { continue }
                let name = url.lastPathComponent
                if name == "Inbox" || name == "Thumbnails" { continue }
                let normalized = CaptureTag.normalizeName(name)
                if !normalized.isEmpty { names.insert(normalized) }
            }
        }
        for entry in entries where shows(entry) {
            if let project = entry.projectTag?.name, !project.isEmpty {
                names.insert(project)
            }
        }
        if !showPhotoScreenshots {
            let album = PhotoScreenshotAlbum.projectName
            let hasOwnFiles = entries.contains { entry in
                entry.photoAssetID == nil
                    && entry.projectTag?.name.caseInsensitiveCompare(album) == .orderedSame
            }
            if !hasOwnFiles {
                names = names.filter { $0.caseInsensitiveCompare(album) != .orderedSame }
            }
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Display names already used in each project, excluding one capture. Keys are lowercased.
    func siblingIndex(excluding captureID: UUID) -> [String: [String]] {
        var grouped: [String: Set<String>] = [:]
        func add(_ project: String, _ name: String) {
            let projectKey = project.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !projectKey.isEmpty, !base.isEmpty else { return }
            grouped[projectKey, default: []].insert(base)
        }
        for entry in entries where shows(entry) && entry.id != captureID {
            if let project = entry.projectTag?.name {
                add(project, entry.displayName)
            }
        }
        let root = AppGroupInbox.capturesRoot
        let excludedFile = entries.first { $0.id == captureID }?.fileURL.standardizedFileURL
        if let children = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for directory in children {
                let isDirectory = (try? directory.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                guard isDirectory else { continue }
                let project = directory.lastPathComponent
                if project == "Inbox" || project == "Thumbnails" { continue }
                guard let files = try? FileManager.default.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for file in files {
                    let fileIsDirectory = (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                    guard !fileIsDirectory else { continue }
                    if file.standardizedFileURL == excludedFile { continue }
                    add(project, file.deletingPathExtension().lastPathComponent)
                }
            }
        }
        return grouped.mapValues { $0.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }
    }

    func entries(in project: String?) -> [LibraryEntry] {
        let scoped: [LibraryEntry]
        if let project {
            scoped = entries.filter { $0.projectTag?.name.caseInsensitiveCompare(project) == .orderedSame }
        } else {
            scoped = entries
        }
        return scoped.filter(shows)
    }

    private func shows(_ entry: LibraryEntry) -> Bool {
        if showPhotoScreenshots || entry.photoAssetID == nil { return true }
        return entry.projectTag?.name.caseInsensitiveCompare(PhotoScreenshotAlbum.projectName) != .orderedSame
    }

    func entry(id: UUID) -> LibraryEntry? {
        entries.first { $0.id == id }
    }

    @discardableResult
    func importFile(at url: URL, kind: LibraryEntry.Kind? = nil) -> LibraryEntry? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        AppGroupInbox.prepareDirectories()
        let resolvedKind = kind ?? Self.kind(for: url)
        let ext = url.pathExtension.isEmpty ? (resolvedKind == .recording ? "mp4" : "png") : url.pathExtension
        let filename = Self.freshFilename(extension: ext)
        let destination = AppGroupInbox.capturesRoot.appendingPathComponent(filename)
        do {
            if resolvedKind == .screenshot, let image = UIImage(contentsOfFile: url.path),
               let data = Self.normalizedPNG(image) {
                try data.write(to: destination.deletingPathExtension().appendingPathExtension("png"), options: .atomic)
                return addStoredFile(at: destination.deletingPathExtension().appendingPathExtension("png"), kind: .screenshot)
            }
            try FileManager.default.copyItem(at: url, to: destination)
            return addStoredFile(at: destination, kind: resolvedKind)
        } catch {
            return nil
        }
    }

    @discardableResult
    func importImage(_ image: UIImage) -> LibraryEntry? {
        AppGroupInbox.prepareDirectories()
        guard let data = Self.normalizedPNG(image) else { return nil }
        let destination = AppGroupInbox.capturesRoot.appendingPathComponent(Self.freshFilename(extension: "png"))
        do {
            try data.write(to: destination, options: .atomic)
            return addStoredFile(at: destination, kind: .screenshot)
        } catch {
            return nil
        }
    }

    func ingestInbox() {
        AppGroupInbox.prepareDirectories()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: AppGroupInbox.inboxURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }

        for file in files {
            if file.lastPathComponent.contains(".partial.") { continue }
            let kind = Self.kind(for: file)
            let destination = AppGroupInbox.capturesRoot.appendingPathComponent(file.lastPathComponent)
            let target = Self.uniqueURL(destination)
            do {
                try FileManager.default.moveItem(at: file, to: target)
                _ = addStoredFile(at: target, kind: kind)
            } catch {
                continue
            }
        }
    }

    func rename(id: UUID, to rawName: String) -> Bool {
        guard let index = stored.firstIndex(where: { $0.id == id }) else { return false }
        let cleaned = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        let previousPath = stored[index].path
        let currentURL = AppGroupInbox.capturesRoot.appendingPathComponent(stored[index].path)
        let ext = currentURL.pathExtension
        let base = cleaned.replacingOccurrences(of: "/", with: "-")
        let newURL = Self.uniqueURL(currentURL.deletingLastPathComponent().appendingPathComponent(base).appendingPathExtension(ext), excluding: currentURL)
        if newURL != currentURL {
            do {
                try FileManager.default.moveItem(at: currentURL, to: newURL)
            } catch {
                return false
            }
            stored[index].path = Self.relativePath(of: newURL)
        }
        stored[index].customName = newURL.deletingPathExtension().lastPathComponent
        if stored[index].path != previousPath {
            AttachedLibraryFolder.syncLocalCapture(from: previousPath, to: stored[index].path)
        }
        persist()
        publish()
        return true
    }

    func setProject(id: UUID, name rawName: String?) -> Bool {
        guard let index = stored.firstIndex(where: { $0.id == id }) else { return false }
        let previousPath = stored[index].path
        var tags = stored[index].tags.filter { $0.kind != .project }
        let fileURL = AppGroupInbox.capturesRoot.appendingPathComponent(stored[index].path)
        let root = AppGroupInbox.capturesRoot.standardizedFileURL

        if let rawName, let cleaned = OrganizeLabels.sanitizedProjectName(rawName) {
            let project = CaptureTag.normalizeName(cleaned)
            guard !project.isEmpty else { return false }
            tags.append(CaptureTag(kind: .project, name: project))
            let directory = root.appendingPathComponent(project, isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = Self.uniqueURL(directory.appendingPathComponent(fileURL.lastPathComponent))
            if fileURL.standardizedFileURL != destination.standardizedFileURL {
                do {
                    try FileManager.default.moveItem(at: fileURL, to: destination)
                } catch {
                    return false
                }
                stored[index].path = Self.relativePath(of: destination)
            }
        } else if fileURL.deletingLastPathComponent().standardizedFileURL != root {
            let destination = Self.uniqueURL(root.appendingPathComponent(fileURL.lastPathComponent))
            do {
                try FileManager.default.moveItem(at: fileURL, to: destination)
            } catch {
                return false
            }
            stored[index].path = Self.relativePath(of: destination)
        }

        stored[index].tags = CaptureTag.sorted(tags)
        AttachedLibraryFolder.syncLocalCapture(from: previousPath, to: stored[index].path)
        persist()
        publish()
        return true
    }

    func addCustomTag(id: UUID, name: String) {
        guard let index = stored.firstIndex(where: { $0.id == id }) else { return }
        let normalized = CaptureTag.normalizeName(name)
        guard !normalized.isEmpty else { return }
        if stored[index].tags.contains(where: { $0.kind == .custom && $0.name.caseInsensitiveCompare(normalized) == .orderedSame }) {
            return
        }
        stored[index].tags.append(CaptureTag(kind: .custom, name: normalized))
        stored[index].tags = CaptureTag.sorted(stored[index].tags)
        persist()
        publish()
    }

    func delete(id: UUID) {
        guard let index = stored.firstIndex(where: { $0.id == id }) else { return }
        let item = stored.remove(at: index)
        PhotoScreenshotAlbum.suppressReimport(assetID: item.photoAssetID, relativePath: item.path)
        AttachedLibraryFolder.removePublishedCapture(localRelativePath: item.path)
        let root = AppGroupInbox.capturesRoot
        try? FileManager.default.removeItem(at: root.appendingPathComponent(item.path))
        if let thumbnailPath = item.thumbnailPath {
            let thumbURL = root.appendingPathComponent(thumbnailPath)
            ThumbnailCache.remove(at: thumbURL)
            try? FileManager.default.removeItem(at: thumbURL)
        }
        if let originalPath = item.originalPath {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(originalPath))
        }
        persist()
        publish()
    }

    func removeTag(id: UUID, tagID: UUID) {
        guard let index = stored.firstIndex(where: { $0.id == id }) else { return }
        let tag = stored[index].tags.first { $0.id == tagID }
        stored[index].tags.removeAll { $0.id == tagID }
        if tag?.kind == .project {
            _ = setProject(id: id, name: nil)
            return
        }
        persist()
        publish()
    }

    /// Removes a project folder from the catalog.
    /// - Parameter deleteContents: When `true`, deletes every capture in the project.
    ///   When `false`, moves those captures to no project (library root).
    @discardableResult
    func deleteProject(named rawName: String, deleteContents: Bool) -> Bool {
        let normalized = CaptureTag.normalizeName(rawName)
        guard !normalized.isEmpty else { return false }
        if normalized.caseInsensitiveCompare("Inbox") == .orderedSame
            || normalized.caseInsensitiveCompare("Thumbnails") == .orderedSame {
            return false
        }

        let memberIDs = stored.compactMap { item -> UUID? in
            let matches = item.tags.contains {
                $0.kind == .project && $0.name.caseInsensitiveCompare(normalized) == .orderedSame
            }
            return matches ? item.id : nil
        }

        if deleteContents {
            for id in memberIDs {
                delete(id: id)
            }
        } else {
            for id in memberIDs {
                _ = setProject(id: id, name: nil)
            }
        }

        let directory = AppGroupInbox.capturesRoot.appendingPathComponent(normalized, isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.removeItem(at: directory)
        }
        CaptureDestinationMappingCache.shared.removeProductFolder(normalized)
        AttachedLibraryFolder.removePublishedProjectIfEmpty(named: normalized)
        projectCatalogRevision += 1
        if memberIDs.isEmpty {
            persist()
            publish()
        }
        return true
    }

    @discardableResult
    func renameProject(from oldName: String, to rawNewName: String) -> Bool {
        let normalizedOld = CaptureTag.normalizeName(oldName)
        guard !normalizedOld.isEmpty, let cleanedNew = OrganizeLabels.sanitizedProjectName(rawNewName) else {
            return false
        }
        let normalizedNew = CaptureTag.normalizeName(cleanedNew)
        guard !normalizedNew.isEmpty else { return false }
        if normalizedOld == normalizedNew { return true }

        let root = AppGroupInbox.capturesRoot.standardizedFileURL
        let oldURL = root.appendingPathComponent(normalizedOld, isDirectory: true)
        let newURL = root.appendingPathComponent(normalizedNew, isDirectory: true)
        let fileManager = FileManager.default
        let oldExists = fileManager.fileExists(atPath: oldURL.path)
        let newExists = fileManager.fileExists(atPath: newURL.path)
        let isCaseOnly = normalizedOld.caseInsensitiveCompare(normalizedNew) == .orderedSame
        if oldExists {
            if newExists, !isCaseOnly { return false }
            do {
                if isCaseOnly {
                    let temp = root.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
                    try fileManager.moveItem(at: oldURL, to: temp)
                    try fileManager.moveItem(at: temp, to: newURL)
                } else {
                    try fileManager.moveItem(at: oldURL, to: newURL)
                }
            } catch {
                return false
            }
        } else if newExists, !isCaseOnly {
            return false
        }

        for index in stored.indices {
            let fileURL = root.appendingPathComponent(stored[index].path).standardizedFileURL
            if fileURL.path.hasPrefix(oldURL.path) {
                let suffix = String(fileURL.path.dropFirst(oldURL.path.count))
                stored[index].path = Self.relativePath(of: URL(fileURLWithPath: newURL.path + suffix))
            }
            stored[index].tags = stored[index].tags.map { tag in
                guard tag.kind == .project, tag.name.caseInsensitiveCompare(normalizedOld) == .orderedSame else { return tag }
                return CaptureTag(id: tag.id, kind: .project, name: normalizedNew)
            }
        }
        CaptureDestinationMappingCache.shared.renameProductFolder(from: normalizedOld, to: normalizedNew)
        AttachedLibraryFolder.renamePublishedProject(from: normalizedOld, to: normalizedNew)
        persist()
        publish()
        return true
    }

    func replaceScreenshot(id: UUID, with image: UIImage) -> Bool {
        guard let index = stored.firstIndex(where: { $0.id == id }) else { return false }
        guard stored[index].kind == .screenshot, let data = Self.normalizedPNG(image) else { return false }
        let root = AppGroupInbox.capturesRoot
        let url = root.appendingPathComponent(stored[index].path)
        do {
            if stored[index].originalPath == nil {
                let directory = root.appendingPathComponent("Originals", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let destination = directory.appendingPathComponent("\(stored[index].id.uuidString).png")
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: url, to: destination)
                stored[index].originalPath = Self.relativePath(of: destination)
            }
            try data.write(to: url, options: .atomic)
            // Build the thumb from the in-memory image so ImageIO cannot serve a stale URL decode.
            stored[index].thumbnailPath = Self.writeThumbnail(from: image, id: stored[index].id)
            persist()
            publish()
            return true
        } catch {
            return false
        }
    }

    func addRecording(at url: URL, name: String) -> LibraryEntry? {
        AppGroupInbox.prepareDirectories()
        let destination = AppGroupInbox.capturesRoot.appendingPathComponent(name)
        let target = Self.uniqueURL(destination)
        do {
            if url.standardizedFileURL != target.standardizedFileURL {
                try FileManager.default.moveItem(at: url, to: target)
            }
            return addStoredFile(at: target, kind: .recording)
        } catch {
            return nil
        }
    }

    func apply(suggestion: RenameSuggestion, to id: UUID, fingerprint: String) -> Bool {
        if suggestion.hasRename, let name = suggestion.suggestedName {
            _ = rename(id: id, to: name)
        }
        if suggestion.hasProject, let project = suggestion.suggestedProject {
            guard setProject(id: id, name: project) else { return false }
            CaptureDestinationMappingCache.shared.confirm(
                fingerprint: fingerprint,
                suggestion: suggestion,
                source: .localLLM
            )
        }
        return true
    }

    private func registerImportedFiles(_ files: [AttachedLibraryFolder.ImportedFile]) {
        guard !files.isEmpty else { return }
        for file in files {
            let relative = Self.relativePath(of: file.destination)
            if stored.contains(where: { $0.path == relative }) { continue }
            _ = addStoredFile(at: file.destination, kind: file.kind, createdAt: file.createdAt, commit: false)
        }
        stored.sort { $0.createdAt > $1.createdAt }
        persist()
        publish()
    }

    private func registerPhotoScreenshots(_ files: [PhotoScreenshotAlbum.ImportedShot]) {
        guard !files.isEmpty else { return }
        for file in files {
            let relative = Self.relativePath(of: file.destination)
            if let index = stored.firstIndex(where: { $0.photoAssetID == file.assetID || $0.path == relative }) {
                stored[index].photoAssetID = file.assetID
                continue
            }
            _ = addStoredFile(
                at: file.destination,
                kind: .screenshot,
                createdAt: file.createdAt,
                photoAssetID: file.assetID,
                commit: false
            )
        }
        stored.sort { $0.createdAt > $1.createdAt }
        persist()
        publish()
    }

    private func addStoredFile(
        at url: URL,
        kind: LibraryEntry.Kind,
        createdAt: Date = Date(),
        photoAssetID: String? = nil,
        commit: Bool = true
    ) -> LibraryEntry {
        let id = UUID()
        let relative = Self.relativePath(of: url)
        let thumb = Self.isVideo(url) ? nil : Self.writeThumbnail(for: url, id: id)
        let entry = LibraryEntry(
            id: id,
            createdAt: createdAt,
            kind: kind,
            relativePath: relative,
            thumbnailRelativePath: thumb,
            customName: url.deletingPathExtension().lastPathComponent,
            tags: projectTag(for: url),
            photoAssetID: photoAssetID,
            originalRelativePath: nil
        )
        stored.insert(StoredCapture(entry: entry), at: 0)
        if Self.isVideo(url) {
            scheduleVideoThumbnail(for: url, id: id, replacingSoftThumbnail: false)
        }
        if commit {
            persist()
            publish()
        }
        return entry
    }

    /// Rewrites thumbnails that were capped well below a full-width card on a 3x phone.
    private func upgradeSoftThumbnails() {
        for item in stored {
            let file = AppGroupInbox.capturesRoot.appendingPathComponent(item.path)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            guard item.thumbnailPath != nil else { continue }
            if item.kind == .recording {
                scheduleVideoThumbnail(for: file, id: item.id, replacingSoftThumbnail: true)
            } else {
                scheduleImageThumbnailUpgrade(for: file, id: item.id)
            }
        }
    }

    private func scheduleImageThumbnailUpgrade(for url: URL, id: UUID) {
        guard thumbnailJobs.insert(id).inserted else { return }
        let thumbnail = AppGroupInbox.thumbnailsURL.appendingPathComponent("\(id.uuidString).jpg")
        Task {
            let relative = await Task.detached(priority: .utility) {
                guard Self.imageThumbnailIsSoft(source: url, thumbnail: thumbnail) else { return nil as String? }
                return Self.writeThumbnail(for: url, id: id)
            }.value
            thumbnailJobs.remove(id)
            guard let relative, let index = stored.firstIndex(where: { $0.id == id }) else { return }
            stored[index].thumbnailPath = relative
            persist()
            publish()
        }
    }

    private func backfillVideoThumbnails() {
        for item in stored where item.kind == .recording && !videoThumbnailExists(item) {
            let file = AppGroupInbox.capturesRoot.appendingPathComponent(item.path)
            scheduleVideoThumbnail(for: file, id: item.id, replacingSoftThumbnail: false)
        }
    }

    private func videoThumbnailExists(_ item: StoredCapture) -> Bool {
        guard let path = item.thumbnailPath else { return false }
        return FileManager.default.fileExists(
            atPath: AppGroupInbox.capturesRoot.appendingPathComponent(path).path
        )
    }

    private func scheduleVideoThumbnail(for url: URL, id: UUID, replacingSoftThumbnail: Bool) {
        guard thumbnailJobs.insert(id).inserted else { return }
        Task {
            if replacingSoftThumbnail {
                let thumbnail = AppGroupInbox.thumbnailsURL.appendingPathComponent("\(id.uuidString).jpg")
                if let edge = Self.pixelLongEdge(of: thumbnail), edge + 8 >= Self.thumbnailMaxPixelSize {
                    thumbnailJobs.remove(id)
                    return
                }
                let stillSoft = await Self.videoThumbnailIsSoft(source: url, thumbnailLongEdge: Self.pixelLongEdge(of: thumbnail))
                guard stillSoft else {
                    thumbnailJobs.remove(id)
                    return
                }
            }
            let relative = await Self.writeVideoThumbnail(for: url, id: id)
            thumbnailJobs.remove(id)
            guard let relative, let index = stored.firstIndex(where: { $0.id == id }) else { return }
            stored[index].thumbnailPath = relative
            persist()
            publish()
        }
    }

    private func projectTag(for url: URL) -> [CaptureTag] {
        let parent = url.deletingLastPathComponent().standardizedFileURL
        let root = AppGroupInbox.capturesRoot.standardizedFileURL
        guard parent != root else { return [] }
        let name = CaptureTag.normalizeName(parent.lastPathComponent)
        guard !name.isEmpty, name != "Inbox", name != "Thumbnails", name != "Originals" else { return [] }
        return [CaptureTag(kind: .project, name: name)]
    }

    private func reconcileWithDisk() {
        let root = AppGroupInbox.capturesRoot
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let known = Set(stored.map(\.path))
        var found: [URL] = []
        for case let url as URL in enumerator {
            if url.path.contains("/Inbox/") || url.path.contains("/Thumbnails/") || url.path.contains("/Originals/") { continue }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if isDirectory == true { continue }
            let ext = url.pathExtension.lowercased()
            guard ["png", "jpg", "jpeg", "heic", "mp4", "mov", "m4v"].contains(ext) else { continue }
            let relative = Self.relativePath(of: url)
            if !known.contains(relative) { found.append(url) }
        }
        for url in found {
            let relative = Self.relativePath(of: url)
            _ = addStoredFile(
                at: url,
                kind: Self.kind(for: url),
                photoAssetID: PhotoScreenshotAlbum.assetID(matchingRelativePath: relative)
            )
        }

        stored.removeAll { item in
            !FileManager.default.fileExists(atPath: AppGroupInbox.capturesRoot.appendingPathComponent(item.path).path)
        }
        persist()
        publish()
    }

    private func load() {
        guard let data = try? Data(contentsOf: AppGroupInbox.manifestURL),
              let decoded = try? JSONDecoder().decode([StoredCapture].self, from: data) else {
            stored = []
            publish()
            return
        }
        stored = decoded.sorted { $0.createdAt > $1.createdAt }
        publish()
    }

    private func persist() {
        let data = try? JSONEncoder().encode(stored)
        try? data?.write(to: AppGroupInbox.manifestURL, options: .atomic)
    }

    private func publish() {
        entries = stored.map { item in
            LibraryEntry(
                id: item.id,
                createdAt: item.createdAt,
                kind: item.kind,
                relativePath: item.path,
                thumbnailRelativePath: item.thumbnailPath,
                customName: item.customName,
                tags: CaptureTag.sorted(item.tags),
                photoAssetID: item.photoAssetID,
                originalRelativePath: item.originalPath
            )
        }
    }

    private static func kind(for url: URL) -> LibraryEntry.Kind {
        let ext = url.pathExtension.lowercased()
        if ["mp4", "mov", "m4v"].contains(ext) { return .recording }
        return .screenshot
    }

    private static func relativePath(of url: URL) -> String {
        let root = AppGroupInbox.capturesRoot.standardizedFileURL.path
        let full = url.standardizedFileURL.path
        if full.hasPrefix(root) {
            let suffix = String(full.dropFirst(root.count))
            return suffix.hasPrefix("/") ? String(suffix.dropFirst()) : suffix
        }
        return url.lastPathComponent
    }

    private static func freshFilename(extension ext: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return "Grabbit \(formatter.string(from: Date())).\(ext)"
    }

    private static func uniqueURL(_ url: URL, excluding: URL? = nil) -> URL {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: url.path) || url.standardizedFileURL == excluding?.standardizedFileURL {
            return url
        }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let folder = url.deletingLastPathComponent()
        var index = 2
        while true {
            let candidate = folder.appendingPathComponent("\(base) \(index)").appendingPathExtension(ext)
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
    }

    nonisolated private static func normalizedPNG(_ image: UIImage) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.pngData { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    private static func isVideo(_ url: URL) -> Bool {
        ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased())
    }

    /// Longest edge of a library thumbnail. A full-width card on a 3x iPhone is about 1300px.
    nonisolated private static let thumbnailMaxPixelSize = 1600

    nonisolated private static func writeThumbnail(for url: URL, id: UUID) -> String? {
        // Load via Data so ImageIO does not return a cached decode of a previous write.
        guard let data = try? Data(contentsOf: url) else { return nil }
        return writeThumbnail(from: data, id: id)
    }

    nonisolated private static func writeThumbnail(from image: UIImage, id: UUID) -> String? {
        guard let data = normalizedPNG(image) else { return nil }
        return writeThumbnail(from: data, id: id)
    }

    nonisolated private static func writeThumbnail(from data: Data, id: UUID) -> String? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return writeJPEGThumbnail(image, id: id)
    }

    /// Pulls a frame a short way into the clip so a black opening frame is less likely.
    nonisolated private static func writeVideoThumbnail(for url: URL, id: UUID) async -> String? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: thumbnailMaxPixelSize, height: thumbnailMaxPixelSize)

        var times: [CMTime] = [.zero]
        if let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0 {
            let probe = min(1.0, max(0.1, duration.seconds * 0.1))
            if probe < duration.seconds {
                times.insert(CMTime(seconds: probe, preferredTimescale: 600), at: 0)
            }
        }

        for time in times {
            if let (image, _) = try? await generator.image(at: time),
               let relative = writeJPEGThumbnail(image, id: id) {
                return relative
            }
        }
        return nil
    }

    nonisolated private static func writeJPEGThumbnail(_ image: CGImage, id: UUID) -> String? {
        let destination = AppGroupInbox.thumbnailsURL.appendingPathComponent("\(id.uuidString).jpg")
        guard let dest = CGImageDestinationCreateWithURL(destination as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.9,
        ]
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        let relative = "Thumbnails/\(id.uuidString).jpg"
        let cacheURL = AppGroupInbox.capturesRoot.appendingPathComponent(relative)
        // Replace any prior decode keyed by this stable path (annotate overwrites in place).
        ThumbnailCache.put(UIImage(cgImage: image), at: cacheURL)
        return relative
    }

    nonisolated private static func imageThumbnailIsSoft(source: URL, thumbnail: URL) -> Bool {
        let thumbLong = pixelLongEdge(of: thumbnail) ?? 0
        if thumbLong + 8 >= thumbnailMaxPixelSize { return false }
        guard let sourceLong = pixelLongEdge(of: source) else { return false }
        let target = min(sourceLong, thumbnailMaxPixelSize)
        return thumbLong + 8 < target
    }

    nonisolated private static func videoThumbnailIsSoft(source: URL, thumbnailLongEdge: Int?) async -> Bool {
        let asset = AVURLAsset(url: source)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize) else { return false }
        let transform = (try? await track.load(.preferredTransform)) ?? .identity
        let oriented = CGRect(origin: .zero, size: natural).applying(transform)
        let sourceLong = Int(max(abs(oriented.width), abs(oriented.height)).rounded())
        guard sourceLong > 0 else { return false }
        let target = min(sourceLong, thumbnailMaxPixelSize)
        return (thumbnailLongEdge ?? 0) + 8 < target
    }

    nonisolated private static func pixelLongEdge(of url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return nil
        }
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let longEdge = max(width, height)
        return longEdge > 0 ? longEdge : nil
    }
}
