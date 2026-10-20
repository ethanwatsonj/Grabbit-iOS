//
//  ThumbnailCache.swift
//  Grabbit
//

import UIKit

enum ThumbnailCache {
    nonisolated(unsafe) private static let images: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 80
        return cache
    }()
    /// Bumped when a thumbnail file is rewritten so SwiftUI can drop a stale `Image`.
    nonisolated(unsafe) private static var generations: [NSURL: Int] = [:]
    nonisolated private static let queue = DispatchQueue(label: "grabbit.thumbnail-cache", qos: .userInitiated)
    nonisolated private static let lock = NSLock()

    nonisolated static func image(at url: URL) -> UIImage? {
        let key = url as NSURL
        if let cached = images.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        images.setObject(image, forKey: key)
        return image
    }

    /// Identity for gallery cells when the file at `url` is overwritten in place.
    nonisolated static func generation(at url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return generations[url as NSURL] ?? 0
    }

    nonisolated static func put(_ image: UIImage, at url: URL) {
        let key = url as NSURL
        lock.lock()
        generations[key, default: 0] += 1
        lock.unlock()
        images.setObject(image, forKey: key)
    }

    nonisolated static func remove(at url: URL) {
        let key = url as NSURL
        lock.lock()
        generations[key, default: 0] += 1
        lock.unlock()
        images.removeObject(forKey: key)
    }

    nonisolated static func warm(_ urls: [URL]) {
        let missing = urls.filter { images.object(forKey: $0 as NSURL) == nil }
        guard !missing.isEmpty else { return }
        queue.async {
            for url in missing {
                let key = url as NSURL
                if images.object(forKey: key) != nil { continue }
                if let image = UIImage(contentsOfFile: url.path)?.preparingForDisplay() {
                    images.setObject(image, forKey: key)
                }
            }
        }
    }
}
