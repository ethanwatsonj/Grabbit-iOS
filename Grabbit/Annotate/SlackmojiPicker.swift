//
//  SlackmojiPicker.swift
//  Grabbit
//

import SwiftUI
import UIKit

struct SlackmojiPicker: View {
    @ObservedObject private var catalog = SlackmojiCatalog.shared
    var selectedURL: String
    var onSelect: (Slackmoji) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category: String?
    @State private var searchResults: [Slackmoji]?
    @State private var isSearching = false
    @State private var searchError: String?

    private let columns = [GridItem(.adaptive(minimum: 72), spacing: DesignTokens.Spacing.sm)]

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var source: [Slackmoji] {
        if trimmedQuery.isEmpty { return catalog.entries }
        return searchResults ?? []
    }

    private var categories: [String] {
        var names = Set(source.map(\.categoryName))
        if let category { names.insert(category) }
        return names.sorted()
    }

    private var visible: [Slackmoji] {
        source.filter { category == nil || $0.categoryName == category }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                categoryChips
                grid
            }
            .background(DesignTokens.Color.background)
            .navigationTitle("Slackmojis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onAppear { catalog.loadIfNeeded() }
        .task(id: trimmedQuery) { await runSearch(trimmedQuery) }
    }

    private func runSearch(_ text: String) async {
        guard !text.isEmpty else {
            searchResults = nil
            searchError = nil
            isSearching = false
            return
        }
        isSearching = true
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            let results = try await SlackmojiCatalog.search(text)
            guard !Task.isCancelled else { return }
            searchResults = results
            searchError = nil
        } catch {
            guard !Task.isCancelled else { return }
            searchResults = []
            searchError = "Couldn't search Slackmojis."
        }
        isSearching = false
    }

    private var searchField: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(DesignTokens.Color.textSecondary)
            TextField("Search", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .background(DesignTokens.Color.field, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.top, DesignTokens.Spacing.md)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                chip("All", selected: category == nil) { category = nil }
                ForEach(categories, id: \.self) { name in
                    chip(name, selected: category == name) { category = name }
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.lg)
            .padding(.vertical, DesignTokens.Spacing.md)
        }
    }

    private var grid: some View {
        Group {
            if !trimmedQuery.isEmpty, isSearching, visible.isEmpty {
                ProgressView("Searching")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !trimmedQuery.isEmpty, let searchError, visible.isEmpty {
                Text(searchError)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if trimmedQuery.isEmpty, catalog.entries.isEmpty, catalog.isLoading {
                ProgressView("Loading Slackmojis")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if trimmedQuery.isEmpty, let errorMessage = catalog.errorMessage, catalog.entries.isEmpty {
                Text(errorMessage)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                Text("No matches")
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: DesignTokens.Spacing.sm) {
                        ForEach(visible) { item in
                            Button {
                                onSelect(item)
                            } label: {
                                SlackmojiThumbnail(url: item.imageURL)
                                    .frame(width: 56, height: 56)
                                    .frame(maxWidth: .infinity)
                                    .padding(DesignTokens.Spacing.sm)
                                    .background(
                                        item.imageURL.absoluteString == selectedURL
                                            ? DesignTokens.Color.primary.opacity(0.35)
                                            : DesignTokens.Color.surface,
                                        in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.name)
                        }
                    }
                    .padding(.horizontal, DesignTokens.Spacing.lg)
                    .padding(.bottom, DesignTokens.Spacing.lg)
                    if catalog.isLoading {
                        ProgressView()
                            .padding(.bottom, DesignTokens.Spacing.lg)
                    }
                }
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, DesignTokens.Spacing.md)
            .padding(.vertical, DesignTokens.Spacing.sm)
            .foregroundStyle(selected ? DesignTokens.Color.textOnPrimary : DesignTokens.Color.textPrimary)
            .background(selected ? DesignTokens.Color.primary : DesignTokens.Color.surface, in: Capsule())
    }
}

struct SlackmojiThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .task(id: url) {
            image = await SlackmojiImageCache.shared.image(for: url)
        }
    }
}
