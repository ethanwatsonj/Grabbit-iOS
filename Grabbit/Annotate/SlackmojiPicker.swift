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

/// Non-scrolling sticker tray: as many Slackmojis as fit, then a far-right library control.
struct StickerPreviewStrip: View {
    @ObservedObject private var catalog = SlackmojiCatalog.shared
    @Binding var selectedURL: String
    @Binding var selectedName: String
    var onOpenLibrary: () -> Void

    private let thumb: CGFloat = 28
    private let cellPad: CGFloat = 6
    private let spacing: CGFloat = 4
    private let moreWidth: CGFloat = 36
    private let horizontalPadding: CGFloat = 12

    private var cellSize: CGFloat { thumb + cellPad * 2 }

    var body: some View {
        GeometryReader { geo in
            let capacity = slotCapacity(for: geo.size.width)
            let orphan = orphanSelectedURL
            let catalogBudget = orphan == nil ? capacity : max(0, capacity - 1)
            let items = previewItems(maxCount: catalogBudget)

            HStack(spacing: spacing) {
                ForEach(items) { item in
                    stickerButton(
                        url: item.imageURL,
                        name: item.name,
                        selected: item.imageURL.absoluteString == selectedURL
                    ) {
                        selectedURL = item.imageURL.absoluteString
                        selectedName = item.name
                    }
                }

                if let orphan {
                    stickerButton(
                        url: orphan,
                        name: selectedName.isEmpty ? "Selected sticker" : selectedName,
                        selected: true
                    ) {}
                }

                Spacer(minLength: 0)

                Button(action: onOpenLibrary) {
                    Image(systemName: "square.grid.2x2")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .frame(width: moreWidth, height: cellSize)
                        .background(
                            DesignTokens.Color.separator.opacity(0.55),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More Slackmojis")
            }
            .padding(.horizontal, horizontalPadding)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
        }
        .frame(height: cellSize + 8)
        .background(DesignTokens.Color.surface)
        .onAppear {
            catalog.loadIfNeeded()
            ensureSelection()
        }
        .onChange(of: catalog.entries.map(\.id)) { _, _ in
            ensureSelection()
        }
    }

    private func stickerButton(
        url: URL,
        name: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            SlackmojiThumbnail(url: url)
                .frame(width: thumb, height: thumb)
                .padding(cellPad)
                .background(
                    selected ? DesignTokens.Color.primary.opacity(0.35) : Color.clear,
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// How many sticker cells fit beside the far-right library button (no scrolling).
    private func slotCapacity(for width: CGFloat) -> Int {
        let available = width - horizontalPadding * 2 - moreWidth - spacing
        guard available >= cellSize else { return 0 }
        return Int(floor((available + spacing) / (cellSize + spacing)))
    }

    private func previewItems(maxCount: Int) -> [Slackmoji] {
        let entries = catalog.entries
        guard maxCount > 0 else { return [] }
        let head = Array(entries.prefix(maxCount))
        guard let selected = entries.first(where: { $0.imageURL.absoluteString == selectedURL }) else {
            return head
        }
        // Keep a library pick visible even when it falls outside the fitted prefix.
        if head.contains(where: { $0.id == selected.id }) { return head }
        if maxCount == 1 { return [selected] }
        return Array(entries.filter { $0.id != selected.id }.prefix(maxCount - 1)) + [selected]
    }

    /// Selected via search / library but not present in the browsable catalog prefix source.
    private var orphanSelectedURL: URL? {
        guard !selectedURL.isEmpty,
              let url = URL(string: selectedURL),
              !catalog.entries.contains(where: { $0.imageURL.absoluteString == selectedURL })
        else { return nil }
        return url
    }

    private func ensureSelection() {
        guard selectedURL.isEmpty, let first = catalog.entries.first else { return }
        selectedURL = first.imageURL.absoluteString
        selectedName = first.name
    }
}
