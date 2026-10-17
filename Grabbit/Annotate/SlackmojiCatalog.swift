//
//  SlackmojiCatalog.swift
//  Grabbit
//

import Foundation
import ImageIO
import UIKit

struct Slackmoji: Identifiable, Hashable, Decodable {
    let id: Int
    let name: String
    let imageURL: URL
    let categoryName: String

    enum CodingKeys: String, CodingKey {
        case id, name, category
        case imageURL = "image_url"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        imageURL = try container.decode(URL.self, forKey: .imageURL)
        categoryName = (try? container.decode(Category.self, forKey: .category))?.name ?? "Other"
    }

    private struct Category: Decodable {
        let name: String
    }
}

@MainActor
final class SlackmojiCatalog: ObservableObject {
    static let shared = SlackmojiCatalog()

    @Published private(set) var entries: [Slackmoji] = []
    @Published private(set) var isLoading = false
    @Published private(set) var didFinish = false
    @Published private(set) var errorMessage: String?

    var categories: [String] {
        Array(Set(entries.map(\.categoryName))).sorted()
    }

    private var loadTask: Task<Void, Never>?

    func loadIfNeeded() {
        guard loadTask == nil else { return }
        loadTask = Task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        var page = 0
        var collected: [Slackmoji] = []
        var seen: Set<Int> = []
        do {
            while !Task.isCancelled, page < 100 {
                let batch = try await Self.fetchPage(page)
                let fresh = batch.filter { seen.insert($0.id).inserted }
                if fresh.isEmpty { break }
                collected.append(contentsOf: fresh)
                entries = collected
                page += 1
            }
            didFinish = true
        } catch {
            errorMessage = collected.isEmpty ? "Couldn't load Slackmojis." : nil
            didFinish = !collected.isEmpty
        }
        isLoading = false
    }

    nonisolated static func search(_ query: String) async throws -> [Slackmoji] {
        try await fetch("https://slackmojis.com/emojis/search.json", query: [URLQueryItem(name: "query", value: query)])
    }

    private static func fetchPage(_ page: Int) async throws -> [Slackmoji] {
        try await fetch("https://slackmojis.com/emojis.json", query: [URLQueryItem(name: "page", value: String(page))])
    }

    private nonisolated static func fetch(_ endpoint: String, query: [URLQueryItem]) async throws -> [Slackmoji] {
        var components = URLComponents(string: endpoint)
        components?.queryItems = query
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("Grabbit", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode([Slackmoji].self, from: data)
    }
}

final class SlackmojiImageCache: @unchecked Sendable {
    static let shared = SlackmojiImageCache()

    private let cache = NSCache<NSURL, UIImage>()
    private let lock = NSLock()
    private var inflight: [URL: Task<UIImage?, Never>] = [:]
    private let limiter = SlackmojiFetchLimiter(limit: 8)

    init() {
        cache.countLimit = 240
    }

    func cached(_ url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> UIImage? {
        if let cached = cached(url) { return cached }
        let task: Task<UIImage?, Never> = lock.locked {
            if let existing = inflight[url] { return existing }
            let created = Task {
                await limiter.acquire()
                let image = await Self.fetch(url)
                await limiter.release()
                return image
            }
            inflight[url] = created
            return created
        }
        let image = await task.value
        lock.locked { inflight[url] = nil }
        if let image {
            cache.setObject(image, forKey: url as NSURL)
        }
        return image
    }

    func prefetch(_ urls: [URL]) async {
        await withTaskGroup(of: Void.self) { group in
            for url in urls {
                group.addTask { _ = await self.image(for: url) }
            }
        }
    }

    private static func fetch(_ url: URL) async -> UIImage? {
        var request = URLRequest(url: url)
        request.setValue("Grabbit", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            return firstFrame(from: data)
        } catch {
            return nil
        }
    }

    /// GIFs contribute their first frame so the canvas matches the still export.
    private static func firstFrame(from data: Data) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

private actor SlackmojiFetchLimiter {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        available = limit
    }

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            available += 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}

private extension NSLock {
    func locked<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
