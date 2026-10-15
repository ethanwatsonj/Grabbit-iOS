//
//  PhotoScreenshotAlbum.swift
//  Grabbit
//
//  Optional copy of the Photos app Screenshots album into the library.
//

import Foundation
import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

nonisolated enum PhotoScreenshotAlbum {
    nonisolated static let projectName = "Screenshots"

    struct ImportedShot: Sendable {
        var destination: URL
        var createdAt: Date
        var assetID: String
    }

    struct SyncReport: Sendable {
        var files: [ImportedShot]
        var pending: Int
        var failed: Int
        var opened: Bool

        var summary: String {
            guard opened else { return "" }
            if files.isEmpty, pending == 0, failed == 0 {
                return "Screenshots are up to date."
            }
            var parts: [String] = []
            if !files.isEmpty {
                parts.append("Imported \(files.count) \(files.count == 1 ? "screenshot" : "screenshots").")
            }
            if pending > 0 {
                parts.append("\(pending) still downloading from iCloud.")
            }
            if failed > 0 {
                parts.append("\(failed) could not be copied.")
            }
            return parts.joined(separator: " ")
        }
    }

    nonisolated private static let preferenceKey = "showPhotoScreenshots"
    nonisolated private static let dismissedMarker = "\u{0}"
    nonisolated private static let importQueue = DispatchQueue(label: "ewew.design.Grabbit.photo-screenshots")

    nonisolated static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: preferenceKey)
    }

    nonisolated static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: preferenceKey)
    }

    static func requestAccess() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
    }

    nonisolated static func importNewShots() async -> SyncReport {
        await withCheckedContinuation { continuation in
            importQueue.async {
                continuation.resume(returning: importNewShotsSync())
            }
        }
    }

    nonisolated static func assetID(matchingRelativePath path: String) -> String? {
        loadLedger().items.first { $0.value == path }?.key
    }

    /// Keeps a removed library copy from being imported again on the next Photos sync.
    nonisolated static func suppressReimport(assetID: String?, relativePath: String) {
        importQueue.sync {
            var ledger = loadLedger()
            var changed = false
            if let assetID, ledger.items[assetID] != nil {
                ledger.items[assetID] = dismissedMarker
                changed = true
            }
            for (key, value) in ledger.items where value == relativePath {
                ledger.items[key] = dismissedMarker
                changed = true
            }
            if changed { saveLedger(ledger) }
        }
    }

    nonisolated private static func importNewShotsSync() -> SyncReport {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return SyncReport(files: [], pending: 0, failed: 0, opened: false)
        }

        let collections = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum,
            subtype: .smartAlbumScreenshots,
            options: nil
        )
        guard let collection = collections.firstObject else {
            return SyncReport(files: [], pending: 0, failed: 0, opened: true)
        }

        let fetch = PHFetchOptions()
        fetch.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetch.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        let assets = PHAsset.fetchAssets(in: collection, options: fetch)

        AppGroupInbox.prepareDirectories()
        let capturesRoot = AppGroupInbox.capturesRoot.standardizedFileURL
        let folder = capturesRoot.appendingPathComponent(projectName, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var ledger = loadLedger()
        var imported: [ImportedShot] = []
        var pending = 0
        var failed = 0

        assets.enumerateObjects { asset, _, _ in
            if let existing = ledger.items[asset.localIdentifier] {
                if existing == dismissedMarker { return }
                let existingURL = capturesRoot.appendingPathComponent(existing)
                if FileManager.default.fileExists(atPath: existingURL.path) { return }
            }

            let request = PHImageRequestOptions()
            request.deliveryMode = .highQualityFormat
            request.isNetworkAccessAllowed = true
            request.version = .current

            guard let loaded = loadImageData(for: asset, options: request) else {
                failed += 1
                return
            }
            guard let data = loaded.data else {
                if loaded.inCloud {
                    pending += 1
                } else {
                    failed += 1
                }
                return
            }

            let ext = filenameExtension(for: loaded.uti) ?? "png"
            let filename = filename(for: asset, extension: ext)
            let destination = uniqueURL(folder.appendingPathComponent(filename))
            do {
                try data.write(to: destination, options: .atomic)
            } catch {
                failed += 1
                return
            }

            let relative = relativePath(of: destination, under: capturesRoot) ?? destination.lastPathComponent
            ledger.items[asset.localIdentifier] = relative
            imported.append(ImportedShot(
                destination: destination,
                createdAt: asset.creationDate ?? Date(),
                assetID: asset.localIdentifier
            ))
        }

        saveLedger(ledger)
        return SyncReport(files: imported, pending: pending, failed: failed, opened: true)
    }

    private struct LoadedImage: Sendable {
        var data: Data?
        var uti: String?
        var inCloud: Bool
    }

    nonisolated private static func loadImageData(for asset: PHAsset, options: PHImageRequestOptions) -> LoadedImage? {
        let semaphore = DispatchSemaphore(value: 0)
        var loaded: LoadedImage?
        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, uti, orientation, info in
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            if degraded { return }
            let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
            let normalized = data.flatMap { normalizedData($0, orientation: orientation, uti: uti) }
            loaded = LoadedImage(data: normalized ?? data, uti: uti, inCloud: inCloud)
            semaphore.signal()
        }
        semaphore.wait()
        return loaded
    }

    nonisolated private static func normalizedData(_ data: Data, orientation: CGImagePropertyOrientation, uti: String?) -> Data? {
        guard orientation != .up else { return data }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return data }
        let oriented = UIImage(cgImage: image, scale: 1, orientation: uiOrientation(orientation))
        if uti == UTType.jpeg.identifier || uti == UTType.heic.identifier {
            return oriented.jpegData(compressionQuality: 0.95) ?? data
        }
        return oriented.pngData() ?? data
    }

    nonisolated private static func uiOrientation(_ orientation: CGImagePropertyOrientation) -> UIImage.Orientation {
        switch orientation {
        case .up: return .up
        case .upMirrored: return .upMirrored
        case .down: return .down
        case .downMirrored: return .downMirrored
        case .left: return .left
        case .leftMirrored: return .leftMirrored
        case .right: return .right
        case .rightMirrored: return .rightMirrored
        }
    }

    nonisolated private static func filenameExtension(for uti: String?) -> String? {
        guard let uti, let type = UTType(uti) else { return nil }
        return type.preferredFilenameExtension
    }

    nonisolated private static func filename(for asset: PHAsset, extension ext: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let stamp = formatter.string(from: asset.creationDate ?? Date())
        return "Screenshot \(stamp).\(ext)"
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

    nonisolated private static func relativePath(of url: URL, under root: URL) -> String? {
        let rootPath = root.standardizedFileURL.path
        let full = url.standardizedFileURL.path
        guard full == rootPath || full.hasPrefix(rootPath + "/") else { return nil }
        var suffix = String(full.dropFirst(rootPath.count))
        if suffix.hasPrefix("/") { suffix.removeFirst() }
        return suffix
    }

    nonisolated private static func loadLedger() -> PhotoScreenshotLedger {
        guard let data = try? Data(contentsOf: ledgerURL),
              let decoded = try? JSONDecoder().decode(PhotoScreenshotLedger.self, from: data) else {
            return PhotoScreenshotLedger(items: [:])
        }
        return decoded
    }

    nonisolated private static func saveLedger(_ ledger: PhotoScreenshotLedger) {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        try? data.write(to: ledgerURL, options: .atomic)
    }

    nonisolated private static var ledgerURL: URL {
        AppGroupInbox.capturesRoot.appendingPathComponent("photo-screenshots.json")
    }
}

private nonisolated struct PhotoScreenshotLedger: Codable, Sendable {
    var items: [String: String]
}
