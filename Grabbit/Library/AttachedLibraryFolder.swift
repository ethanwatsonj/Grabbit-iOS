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
            dismissImportedCaptureOnQueue(localRelativePath: relativePath)
        }
    }

    /// Creates the project folder in the attached directory.
    nonisolated static func publishProject(named name: String) {
        importQueue.sync {
            publishProjectOnQueue(named: name)
        }
    }

    /// Keeps a folder copy aligned with a local capture after it is assigned, renamed, or moved.
    nonisolated static func syncLocalCapture(from oldPath: String, to newPath: String) {
        importQueue.sync {
            var ledger = loadLedger()
            syncLocalCaptureOnQueue(from: oldPath, to: newPath, ledger: &ledger)
            saveLedger(ledger)
        }
    }

    /// Deletes a folder copy Grabbit created. Leaves a file the user originally placed in the folder.
    nonisolated static func removePublishedCapture(localRelativePath: String) {
        importQueue.sync {
            var ledger = loadLedger()
            removePublishedCaptureOnQueue(localRelativePath: localRelativePath, ledger: &ledger)
            saveLedger(ledger)
        }
    }

    nonisolated static func renamePublishedProject(from oldName: String, to newName: String) {
        importQueue.sync {
            renamePublishedProjectOnQueue(from: oldName, to: newName)
        }
    }

    /// Removes the attached project folder when nothing the user placed there remains.
    nonisolated static func removePublishedProjectIfEmpty(named name: String) {
        importQueue.sync {
            removePublishedProjectIfEmptyOnQueue(named: name)
        }
    }

    nonisolated static func mirrorLocalProjects() async {
        await withCheckedContinuation { continuation in
            importQueue.async {
                mirrorLocalProjectsOnQueue()
                continuation.resume()
            }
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
                if existing.dismissed { continue }
                let existingURL = capturesRoot.appendingPathComponent(existing.localPath)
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
            let localPath = relativePath(of: destination, under: capturesRoot) ?? destination.lastPathComponent
            ledger.items[sourceRelative] = FolderLink(localPath: localPath, origin: .imported)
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

    nonisolated private static func uniqueURL(_ url: URL, excluding: URL? = nil) -> URL {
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

    nonisolated private static func publishProjectOnQueue(named name: String) {
        guard !isReservedProject(name) else { return }
        withAttachedRoot { root in
            _ = projectDirectory(named: name, in: root, create: true)
        }
    }

    nonisolated private static func mirrorLocalProjectsOnQueue() {
        let capturesRoot = AppGroupInbox.capturesRoot
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: capturesRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var ledger = loadLedger()
        withAttachedRoot { root in
            for url in children {
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                guard isDirectory else { continue }
                let name = url.lastPathComponent
                guard !isReservedProject(name) else { continue }
                _ = projectDirectory(named: name, in: root, create: true)
                exportUnlinkedFiles(inProject: name, root: root, ledger: &ledger)
            }
        }
        saveLedger(ledger)
    }

    nonisolated private static func syncLocalCaptureOnQueue(
        from oldPath: String,
        to newPath: String,
        ledger: inout AttachedFolderLedger
    ) {
        let keys = ledger.items.keys.filter { key in
            guard let link = ledger.items[key], !link.dismissed else { return false }
            return link.localPath == oldPath || link.localPath == newPath
        }

        if keys.contains(where: { ledger.items[$0]?.origin == .imported }) {
            for key in keys {
                guard var link = ledger.items[key] else { continue }
                if link.origin == .imported {
                    link.localPath = newPath
                    ledger.items[key] = link
                }
            }
            withAttachedRoot { root in
                for key in keys {
                    guard ledger.items[key]?.origin == .exported else { continue }
                    let remote = root.appendingPathComponent(key)
                    if FileManager.default.fileExists(atPath: remote.path) {
                        try? coordinatedRemove(remote)
                    }
                    ledger.items.removeValue(forKey: key)
                }
            }
            return
        }

        guard let project = projectName(inLocalPath: newPath) else {
            var opened = false
            withAttachedRoot { root in
                opened = true
                for key in keys {
                    let remote = root.appendingPathComponent(key)
                    if FileManager.default.fileExists(atPath: remote.path) {
                        guard (try? coordinatedRemove(remote)) != nil else {
                            ledger.items[key] = .dismissed
                            continue
                        }
                    }
                    ledger.items.removeValue(forKey: key)
                }
            }
            if !opened {
                for key in keys where ledger.items[key]?.dismissed == false {
                    ledger.items[key] = .dismissed
                }
            }
            return
        }

        let filename = URL(fileURLWithPath: newPath).lastPathComponent
        let localURL = AppGroupInbox.capturesRoot.appendingPathComponent(newPath)
        guard FileManager.default.fileExists(atPath: localURL.path) else { return }

        withAttachedRoot { root in
            guard let folder = projectDirectory(named: project, in: root, create: true) else { return }
            if let exportedKey = keys.first(where: { ledger.items[$0]?.origin == .exported }) {
                let current = root.appendingPathComponent(exportedKey)
                let desired = folder.appendingPathComponent(filename)
                if current.standardizedFileURL != desired.standardizedFileURL {
                    let destination = uniqueURL(desired, excluding: current)
                    do {
                        try coordinatedMove(from: current, to: destination)
                        ledger.items.removeValue(forKey: exportedKey)
                        let relative = relativePath(of: destination, under: root) ?? "\(folder.lastPathComponent)/\(destination.lastPathComponent)"
                        ledger.items[relative] = FolderLink(localPath: newPath, origin: .exported)
                    } catch {
                        if var link = ledger.items[exportedKey] {
                            link.localPath = newPath
                            ledger.items[exportedKey] = link
                        }
                    }
                } else if var link = ledger.items[exportedKey] {
                    link.localPath = newPath
                    ledger.items[exportedKey] = link
                }
            } else {
                let destination = uniqueURL(folder.appendingPathComponent(filename))
                do {
                    try coordinatedExportCopy(from: localURL, to: destination)
                    let relative = relativePath(of: destination, under: root) ?? "\(folder.lastPathComponent)/\(destination.lastPathComponent)"
                    ledger.items[relative] = FolderLink(localPath: newPath, origin: .exported)
                } catch {
                    return
                }
            }
        }
    }

    nonisolated private static func removePublishedCaptureOnQueue(
        localRelativePath: String,
        ledger: inout AttachedFolderLedger
    ) {
        let keys = ledger.items.keys.filter { ledger.items[$0]?.localPath == localRelativePath }
        var opened = false
        withAttachedRoot { root in
            opened = true
            for key in keys {
                guard let link = ledger.items[key], !link.dismissed, link.origin == .exported else { continue }
                let remote = root.appendingPathComponent(key)
                if FileManager.default.fileExists(atPath: remote.path) {
                    guard (try? coordinatedRemove(remote)) != nil else {
                        ledger.items[key] = .dismissed
                        continue
                    }
                }
                ledger.items.removeValue(forKey: key)
            }
        }
        if !opened {
            for key in keys where ledger.items[key]?.origin == .exported && ledger.items[key]?.dismissed == false {
                ledger.items[key] = .dismissed
            }
        }
        dismissImportedCaptureOnQueue(localRelativePath: localRelativePath, ledger: &ledger)
    }

    nonisolated private static func dismissImportedCaptureOnQueue(localRelativePath: String) {
        var ledger = loadLedger()
        dismissImportedCaptureOnQueue(localRelativePath: localRelativePath, ledger: &ledger)
        saveLedger(ledger)
    }

    nonisolated private static func dismissImportedCaptureOnQueue(
        localRelativePath: String,
        ledger: inout AttachedFolderLedger
    ) {
        for key in ledger.items.keys {
            guard let link = ledger.items[key], !link.dismissed, link.origin == .imported else { continue }
            guard link.localPath == localRelativePath else { continue }
            ledger.items[key] = .dismissed
        }
    }

    nonisolated private static func renamePublishedProjectOnQueue(from oldName: String, to newName: String) {
        guard oldName != newName else { return }
        guard !isReservedProject(oldName), !isReservedProject(newName) else { return }
        var ledger = loadLedger()
        var renamedRemote = false
        withAttachedRoot { root in
            renamedRemote = renameRemoteProjectFolder(from: oldName, to: newName, root: root)
        }
        rewriteProject(in: &ledger, from: oldName, to: newName, rewriteKeys: renamedRemote)
        withAttachedRoot { root in
            exportUnlinkedFiles(inProject: newName, root: root, ledger: &ledger)
        }
        saveLedger(ledger)
    }

    nonisolated private static func removePublishedProjectIfEmptyOnQueue(named name: String) {
        guard !isReservedProject(name) else { return }
        withAttachedRoot { root in
            guard let folder = immediateChild(named: name, in: root) else { return }
            let contents = try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
            guard contents?.isEmpty == true else { return }
            try? coordinatedRemove(folder)
        }
    }

    nonisolated private static func renameRemoteProjectFolder(from oldName: String, to newName: String, root: URL) -> Bool {
        guard let source = immediateChild(named: oldName, in: root) else {
            _ = projectDirectory(named: newName, in: root, create: true)
            return false
        }
        let destination = root.appendingPathComponent(newName, isDirectory: true)
        if source.standardizedFileURL == destination.standardizedFileURL { return true }
        let caseOnly = source.lastPathComponent.caseInsensitiveCompare(newName) == .orderedSame
        do {
            if caseOnly {
                let temporary = root.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
                try coordinatedMove(from: source, to: temporary)
                try coordinatedMove(from: temporary, to: destination)
            } else if !FileManager.default.fileExists(atPath: destination.path) {
                try coordinatedMove(from: source, to: destination)
            } else {
                return false
            }
            return true
        } catch {
            return false
        }
    }

    nonisolated private static func rewriteProject(
        in ledger: inout AttachedFolderLedger,
        from oldName: String,
        to newName: String,
        rewriteKeys: Bool
    ) {
        var updated: [String: FolderLink] = [:]
        for (key, var link) in ledger.items {
            var newKey = key
            if rewriteKeys, let rest = pathSuffix(key, afterProject: oldName) {
                newKey = "\(newName)/\(rest)"
            }
            if !link.localPath.isEmpty, let rest = pathSuffix(link.localPath, afterProject: oldName) {
                link.localPath = "\(newName)/\(rest)"
            }
            if updated[newKey] == nil || updated[newKey]?.dismissed == true {
                updated[newKey] = link
            }
        }
        ledger.items = updated
    }

    nonisolated private static func exportUnlinkedFiles(
        inProject name: String,
        root: URL,
        ledger: inout AttachedFolderLedger
    ) {
        guard !isReservedProject(name) else { return }
        let directory = AppGroupInbox.capturesRoot.appendingPathComponent(name, isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        guard let folder = projectDirectory(named: name, in: root, create: true) else { return }
        var linked = Set(ledger.items.values.filter { !$0.dismissed }.map(\.localPath))
        for file in files {
            let isDirectory = (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            guard !isDirectory else { continue }
            guard mediaExtensions.contains(file.pathExtension.lowercased()) else { continue }
            guard let localRelative = relativePath(of: file, under: AppGroupInbox.capturesRoot) else { continue }
            guard !linked.contains(localRelative) else { continue }
            let destination = uniqueURL(folder.appendingPathComponent(file.lastPathComponent))
            do {
                try coordinatedExportCopy(from: file, to: destination)
            } catch {
                continue
            }
            let remoteRelative = relativePath(of: destination, under: root) ?? "\(folder.lastPathComponent)/\(destination.lastPathComponent)"
            ledger.items[remoteRelative] = FolderLink(localPath: localRelative, origin: .exported)
            linked.insert(localRelative)
        }
    }

    nonisolated private static func pathSuffix(_ path: String, afterProject project: String) -> String? {
        let parts = path.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts[0].caseInsensitiveCompare(project) == .orderedSame else { return nil }
        return parts[1]
    }

    nonisolated private static func projectName(inLocalPath path: String) -> String? {
        let parts = path.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty else { return nil }
        guard !isReservedProject(parts[0]) else { return nil }
        return parts[0]
    }

    nonisolated private static func isReservedProject(_ name: String) -> Bool {
        let reserved = ["Inbox", "Thumbnails", "Originals", PhotoScreenshotAlbum.projectName]
        return reserved.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    nonisolated private static func immediateChild(named name: String, in root: URL) -> URL? {
        let children = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        return children?.first { url in
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return isDirectory && url.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    nonisolated private static func projectDirectory(named name: String, in root: URL, create: Bool) -> URL? {
        if let existing = immediateChild(named: name, in: root) { return existing }
        guard create else { return nil }
        let url = root.appendingPathComponent(name, isDirectory: true)
        do {
            try coordinatedCreateDirectory(url)
            return url
        } catch {
            return nil
        }
    }

    nonisolated private static func withAttachedRoot(_ body: (URL) -> Void) {
        guard let data = try? Data(contentsOf: bookmarkURL) else { return }
        var isStale = false
        guard let root = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else { return }
        let accessing = root.startAccessingSecurityScopedResource()
        defer { if accessing { root.stopAccessingSecurityScopedResource() } }
        if isStale, let refreshed = try? root.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            try? refreshed.write(to: bookmarkURL, options: .atomic)
        }
        body(root)
    }

    nonisolated private static func coordinatedExportCopy(from source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(
            readingItemAt: source,
            options: .withoutChanges,
            writingItemAt: destination,
            options: .forReplacing,
            error: &coordinationError
        ) { readURL, writeURL in
            do {
                try FileManager.default.copyItem(at: readURL, to: writeURL)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
    }

    nonisolated private static func coordinatedMove(from source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var moveError: Error?
        let parent = destination.deletingLastPathComponent()
        NSFileCoordinator().coordinate(
            writingItemAt: source,
            options: .forMoving,
            writingItemAt: parent,
            options: .forMerging,
            error: &coordinationError
        ) { sourceURL, parentURL in
            let target = parentURL.appendingPathComponent(destination.lastPathComponent)
            do {
                try FileManager.default.moveItem(at: sourceURL, to: target)
            } catch {
                moveError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let moveError { throw moveError }
    }

    nonisolated private static func coordinatedRemove(_ url: URL) throws {
        var coordinationError: NSError?
        var removeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { coordinatedURL in
            do {
                try FileManager.default.removeItem(at: coordinatedURL)
            } catch {
                removeError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let removeError { throw removeError }
    }

    nonisolated private static func coordinatedCreateDirectory(_ url: URL) throws {
        var coordinationError: NSError?
        var createError: Error?
        let parent = url.deletingLastPathComponent()
        NSFileCoordinator().coordinate(writingItemAt: parent, options: .forMerging, error: &coordinationError) { parentURL in
            let target = parentURL.appendingPathComponent(url.lastPathComponent, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            } catch {
                createError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let createError { throw createError }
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
    var items: [String: FolderLink]
}

private nonisolated enum FolderOrigin: String, Codable, Sendable {
    case imported
    case exported
}

private nonisolated struct FolderLink: Codable, Sendable, Equatable {
    var localPath: String
    var origin: FolderOrigin
    var dismissed: Bool

    static let dismissed = FolderLink(localPath: "", origin: .imported, dismissed: true)

    init(localPath: String, origin: FolderOrigin, dismissed: Bool = false) {
        self.localPath = localPath
        self.origin = origin
        self.dismissed = dismissed
    }

    private enum CodingKeys: String, CodingKey {
        case localPath
        case origin
        case dismissed
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let raw = try? single.decode(String.self) {
            if raw == "\u{0}" {
                self.init(localPath: "", origin: .imported, dismissed: true)
            } else {
                self.init(localPath: raw, origin: .imported)
            }
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let localPath = try container.decode(String.self, forKey: .localPath)
        let origin = try container.decodeIfPresent(FolderOrigin.self, forKey: .origin) ?? .imported
        let dismissed = try container.decodeIfPresent(Bool.self, forKey: .dismissed) ?? false
        self.init(localPath: localPath, origin: origin, dismissed: dismissed)
    }

    func encode(to encoder: Encoder) throws {
        if dismissed {
            var single = encoder.singleValueContainer()
            try single.encode("\u{0}")
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(localPath, forKey: .localPath)
        try container.encode(origin, forKey: .origin)
    }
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
