//
//  ShareViewController.swift
//  ShareExtension
//

import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        label.text = "Saving to Grabbit…"
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        Task { await importItems() }
    }

    private func importItems() async {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        var saved = 0
        for item in items {
            for provider in item.attachments ?? [] {
                let savedMovie = await copy(provider, type: UTType.movie.identifier, ext: "mov")
                let savedImage = savedMovie ? false : await copy(provider, type: UTType.image.identifier, ext: "png")
                if savedMovie || savedImage {
                    saved += 1
                }
            }
        }
        label.text = saved > 0 ? "Saved to Grabbit" : "Nothing to save"
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func copy(_ provider: NSItemProvider, type: String, ext: String) async -> Bool {
        guard provider.hasItemConformingToTypeIdentifier(type) else { return false }
        return await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                guard let url else {
                    continuation.resume(returning: false)
                    return
                }
                let preferred = url.pathExtension.isEmpty ? ext : url.pathExtension
                let ok = (try? AppGroupInbox.copyIntoInbox(from: url, preferredExtension: preferred)) != nil
                continuation.resume(returning: ok)
            }
        }
    }
}
