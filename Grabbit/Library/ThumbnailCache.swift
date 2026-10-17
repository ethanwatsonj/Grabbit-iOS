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
    nonisolated private static let queue = DispatchQueue(label: "grabbit.thumbnail-cache", qos: .userInitiated)

    nonisolated static func image(at url: URL) -> UIImage? {
        let key = url as NSURL
        if let cached = images.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        images.setObject(image, forKey: key)
        return image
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
