//
//  AttachedLibraryFolder.swift
//  Grabbit
//
//  Security-scoped bookmark for a Files / iCloud folder that feeds the library.
//

import Foundation
import UIKit
import UniformTypeIdentifiers

enum AttachedLibraryFolder {
    struct ImportedFile: Sendable {
        var destination: URL
        var kind: LibraryEntry.Kind
        var createdAt: Date
    }

    struct SyncReport: Sendable {
        var files: [ImportedFile]
        var folderName: String?
        var pendingDownloads: Int
        var failed: Int
        var opened: Bool

        var summary: String {
            guard opened else {
                return folderName == nil
                    ? ""
                    : "Could not open the attached folder. Attach it again."
            }
            if files.isEmpty, pendingDownloads == 0, failed == 0 {
                return "Folder is up to date."
            }
            var parts: [String] = []
            if !files.isEmpty {
                parts.append("Imported \(files.count) \(files.count == 1 ? "capture" : "captures").")
            }
            if pendingDownloads > 0 {
                parts.append("\(pendingDownloads) still downloading from iCloud.")
            }
            if failed > 0 {
                parts.append("\(failed) could not be copied.")
            }
            return parts.joined(separator: " ")
        }
    }

    nonisolated private static let nameKey = "attachedFolderDisplayName"
    nonisolated private static let tokenKey = "attachedFolderToken"
    nonisolated private static let dismissedMarker = "\u{0}"
    nonisolated private static let importQueue = DispatchQueue(label: "ewew.design.Grabbit.attached-folder")
    nonisolated private static let mediaExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "webp", "mp4", "mov", "m4v"]

    nonisolated static var displayName: String? {
        defaults?.string(forKey: nameKey)
    }

    nonisolated static var isAttached: Bool {
        FileManager.default.fileExists(atPath: bookmarkURL.path)
    }

    nonisolated static func attach(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        AppGroupInbox.prepareDirectories()
        try data.write(to: bookmarkURL, options: .atomic)
        let name = localizedName(for: url)
        let newToken = url.standardizedFileURL.path
        if defaults?.string(forKey: tokenKey) != newToken {
            saveLedger(AttachedFolderLedger(folderToken: newToken, items: [:]))
        }
        defaults?.set(newToken, forKey: tokenKey)
        defaults?.set(name, forKey: nameKey)
    }

    nonisolated static func detach() {
        try? FileManager.default.removeItem(at: bookmarkURL)
        defaults?.removeObject(forKey: nameKey)
    }

    nonisolated static func importNewFiles() async -> SyncReport {
        await withCheckedContinuation { continuation in
            importQueue.async {
                continuation.resume(returning: importNewFilesSync())
            }
        }
    }

    /// Keeps a removed library copy from being imported again on the next folder sync.
    nonisolated static func suppressReimport(of relativePath: String) {
        importQueue.sync {
            var ledger = loadLedger()
            let matches = ledger.items.filter { $0.value == relativePath }.map(\.key)
            guard !matches.isEmpty else { return }
            for key in matches {
                ledger.items[key] = dismissedMarker
            }
            saveLedger(ledger)
        }
    }

    static func presentPicker(onPick: @escaping (URL) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        let delegate = PickerDelegate(onPick: onPick)
        picker.delegate = delegate
        picker.allowsMultipleSelection = false
        objc_setAssociatedObject(picker, &pickerDelegateKey, delegate, .OBJC_ASSOCIATION_RETAIN)
        topViewController()?.present(picker, animated: true)
    }

    nonisolated private static func importNewFilesSync() -> SyncReport {
        guard let data = try? Data(contentsOf: bookmarkURL) else {
            return SyncReport(files: [], folderName: nil, pendingDownloads: 0, failed: 0, opened: true)
        }
        var isStale = false
        guard let root = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return SyncReport(files: [], folderName: displayName, pendingDownloads: 0, failed: 0, opened: false)
        }

        let accessing = root.startAccessingSecurityScopedResource()
        defer { if accessing { root.stopAccessingSecurityScopedResource() } }

        if isStale, let refreshed = try? root.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            try? refreshed.write(to: bookmarkURL, options: .atomic)
        }

        let folderName = localizedName(for: root)
        defaults?.set(folderName, forKey: nameKey)

        let token = defaults?.string(forKey: tokenKey) ?? root.standardizedFileURL.path
        var ledger = loadLedger()
        if ledger.folderToken != token {
            ledger = AttachedFolderLedger(folderToken: token, items: [:])
        }

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isUbiquitousItemKey,
                .ubiquitousItemDownloadingStatusKey,
                .contentModificationDateKey,
            ],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return SyncReport(files: [], folderName: folderName, pendingDownloads: 0, failed: 0, opened: false)
        }

        let capturesRoot = AppGroupInbox.capturesRoot.standardizedFileURL
        var imported: [ImportedFile] = []
        var pending = 0
        var failed = 0

        for case let url as URL in enumerator {
            if isInside(url, capturesRoot) { continue }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if isDirectory { continue }
            guard mediaExtensions.contains(url.pathExtension.lowercased()) else { continue }
            guard let sourceRelative = relativePath(of: url, under: root), !sourceRelative.isEmpty else { continue }

            if needsDownload(url) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                pending += 1
                continue
            }

            if let existing = ledger.items[sourceRelative] {
                if existing == dismissedMarker { continue }
                let existingURL = capturesRoot.appendingPathComponent(existing)
                if FileManager.default.fileExists(atPath: existingURL.path) { continue }
            }

            let parts = sourceRelative.split(separator: "/").map(String.init)
            let project = parts.count > 1 ? parts[0] : nil
            let filename = parts.last ?? url.lastPathComponent
            let folder = project.map { capturesRoot.appendingPathComponent($0, isDirectory: true) } ?? capturesRoot
            let destination = uniqueURL(folder.appendingPathComponent(filename))
            do {
                try FileManager.default.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try coordinatedCopy(from: url, to: destination)
            } catch {
                if isUbiquitous(url) {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                    pending += 1
                } else {
                    failed += 1
                }
                continue
            }

            let created = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            let kind: LibraryEntry.Kind = ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) ? .recording : .screenshot
            ledger.items[sourceRelative] = relativePath(of: destination, under: capturesRoot) ?? destination.lastPathComponent
            imported.append(ImportedFile(destination: destination, kind: kind, createdAt: created))
        }

        saveLedger(ledger)
        return SyncReport(
            files: imported,
            folderName: folderName,
            pendingDownloads: pending,
            failed: failed,
            opened: true
        )
    }

    nonisolated private static func needsDownload(_ url: URL) -> Bool {
        guard isUbiquitous(url) else { return false }
        let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
        return status == .notDownloaded
    }

    nonisolated private static func isUbiquitous(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
    }

    nonisolated private static func coordinatedCopy(from source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { readURL in
            do {
                try FileManager.default.copyItem(at: readURL, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
    }

    nonisolated private static func isInside(_ url: URL, _ root: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        return path == rootPath || path.hasPrefix(rootPath + "/")
    }

    nonisolated private static func relativePath(of url: URL, under root: URL) -> String? {
        let rootPath = root.standardizedFileURL.path
        let full = url.standardizedFileURL.path
        guard full == rootPath || full.hasPrefix(rootPath + "/") else { return nil }
        var suffix = String(full.dropFirst(rootPath.count))
        if suffix.hasPrefix("/") { suffix.removeFirst() }
        return suffix
    }

    nonisolated private static func uniqueURL(_ url: URL) -> URL {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: url.path) { return url }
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

    nonisolated private static func localizedName(for url: URL) -> String {
        (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.lastPathComponent
    }

    nonisolated private static func loadLedger() -> AttachedFolderLedger {
        guard let data = try? Data(contentsOf: ledgerURL),
              let decoded = try? JSONDecoder().decode(AttachedFolderLedger.self, from: data) else {
            return AttachedFolderLedger(folderToken: "", items: [:])
        }
        return decoded
    }

    nonisolated private static func saveLedger(_ ledger: AttachedFolderLedger) {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        try? data.write(to: ledgerURL, options: .atomic)
    }

    nonisolated private static var bookmarkURL: URL {
        AppGroupInbox.capturesRoot.appendingPathComponent("attached-folder.bookmark")
    }

    nonisolated private static var ledgerURL: URL {
        AppGroupInbox.capturesRoot.appendingPathComponent("attached-imports.json")
    }

    nonisolated private static var defaults: UserDefaults? {
        UserDefaults(suiteName: AppGroupInbox.suiteID)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

private nonisolated struct AttachedFolderLedger: Codable, Sendable {
    var folderToken: String
    var items: [String: String]
}

private var pickerDelegateKey: UInt8 = 0

private final class PickerDelegate: NSObject, UIDocumentPickerDelegate {
    let onPick: (URL) -> Void

    init(onPick: @escaping (URL) -> Void) {
        self.onPick = onPick
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        onPick(url)
    }
}
