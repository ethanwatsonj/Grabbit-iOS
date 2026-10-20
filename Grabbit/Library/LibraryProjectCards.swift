//
//  LibraryProjectCards.swift
//  Grabbit
//
//  Project layout: fanned preview stacks that open into a nested project.
//

import SwiftUI

/// One row in the Projects library root — a named project or captures with no project.
struct LibraryProjectBucket: Identifiable, Equatable {
    /// Stable id. Empty string means unfiled.
    let id: String
    let title: String
    let entries: [LibraryEntry]

    var isUnfiled: Bool { id.isEmpty }
    var count: Int { entries.count }
    var previews: [LibraryEntry] { Array(entries.prefix(3)) }

    static func buckets(from library: LibraryStore) -> [LibraryProjectBucket] {
        var result: [LibraryProjectBucket] = library.projectNames.map { name in
            LibraryProjectBucket(
                id: name,
                title: name,
                entries: library.entries(in: name)
            )
        }
        let unfiled = library.entries(in: nil).filter { $0.projectTag == nil }
        if !unfiled.isEmpty {
            result.insert(
                LibraryProjectBucket(id: "", title: "No project", entries: unfiled),
                at: 0
            )
        }
        return result
    }
}

/// Fanned stack of a few capture thumbnails with the project name underneath.
struct LibraryProjectCard: View {
    let bucket: LibraryProjectBucket
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                fan
                    .frame(maxWidth: .infinity)
                    .frame(height: 168)
                    .background(DesignTokens.Color.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous)
                            .strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
                    }
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sm) {
                    Text(bucket.title)
                        .font(DesignTokens.Typography.font(size: 16, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(countLabel)
                        .font(DesignTokens.Typography.font(size: 13, weight: .medium))
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                }
                .padding(.horizontal, DesignTokens.Spacing.xs)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(bucket.title), \(countLabel)")
        .accessibilityAddTraits(.isButton)
    }

    private var countLabel: String {
        bucket.count == 1 ? "1 capture" : "\(bucket.count) captures"
    }

    private var fan: some View {
        let previews = bucket.previews
        return ZStack {
            if previews.isEmpty {
                Image(systemName: "folder")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
            } else {
                ForEach(Array(previews.enumerated()), id: \.element.id) { index, entry in
                    fanCard(entry)
                        .rotationEffect(.degrees(fanAngle(index: index, count: previews.count)))
                        .offset(x: fanOffset(index: index, count: previews.count))
                        .zIndex(Double(index))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                }
            }
        }
    }

    private func fanCard(_ entry: LibraryEntry) -> some View {
        let thumbURL = entry.thumbnailURL
        let image = thumbURL.flatMap { ThumbnailCache.image(at: $0) }
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
        return ZStack {
            shape.fill(DesignTokens.Color.separator)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFill()
            } else {
                Image(systemName: entry.isRecording ? "video" : "photo")
                    .foregroundStyle(DesignTokens.Color.textSecondary)
            }
        }
        .frame(width: 88, height: 132)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(DesignTokens.Color.background.opacity(0.9), lineWidth: 2)
        }
        .id(thumbURL.map { ThumbnailCache.generation(at: $0) } ?? 0)
    }

    private func fanAngle(index: Int, count: Int) -> Double {
        guard count > 1 else { return 0 }
        if count == 2 { return index == 0 ? -7 : 7 }
        return [-10, 0, 10][index]
    }

    private func fanOffset(index: Int, count: Int) -> CGFloat {
        guard count > 1 else { return 0 }
        if count == 2 { return index == 0 ? -22 : 22 }
        return CGFloat([-34, 0, 34][index])
    }
}
