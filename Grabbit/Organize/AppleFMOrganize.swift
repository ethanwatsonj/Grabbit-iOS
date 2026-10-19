//
//  AppleFMOrganize.swift
//  Grabbit
//
//  On-device Foundation Models path for Auto Organize.
//  The filename is a description of the image, not a line copied from the screen.
//

import CoreGraphics
import Foundation
import FoundationModels

@Generable
struct LLMRenameAndProjectResult {
    @Guide(description: """
        Short Title Case filename, about 3–7 words, with no extension, describing \
        what the image or video still is about in your own words. Never quote, \
        copy, or lightly edit a line of text visible on the screen. Ignore window \
        chrome unless that chrome is the subject. Do not return the folder name by \
        itself. Empty only when truly unusable. Never output filename, name, or title.
        """)
    var suggestedName: String

    @Guide(description: """
        Copy one existing project folder name only when the capture clearly belongs \
        there: the same product or workspace, People only for a real person, face, \
        or call, or Mobile UI for a phone screen when that folder exists and no closer \
        product folder matches. Otherwise return an empty string. Never invent a new folder. Never \
        output the word project.
        """)
    var suggestedProject: String

    @Guide(description: "Confidence from 0 to 1")
    var confidence: Double
}

nonisolated enum AppleFMOrganize {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel(useCase: .general).availability {
            return true
        }
        if case .available = SystemLanguageModel(useCase: .contentTagging).availability {
            return true
        }
        return false
    }

    static func suggestRenameAndProject(
        image: CGImage,
        ocrText: String,
        existingProjects: [String]
    ) async -> RenameSuggestion? {
        guard isAvailable else { return nil }
        let instructions = """
            You help organize screenshots and screen recordings for a design annotation app.
            Look at the image. suggestedName is a short Title Case title, about 3–7 words, \
            that describes what the image or video still is about, written in your own words. \
            Never quote, copy, or lightly edit a line of text visible on the screen. OCR is \
            only a spelling hint. Ignore window chrome (sidebar, tabs, Agents, New Chat) \
            unless that chrome is the subject. Do not return the folder name by itself. \
            Never include the word Screenshot (or Screen Recording) in suggestedName — \
            name the subject, not the capture medium.
            suggestedProject must be copied from the existing folder list only when the \
            capture clearly belongs there (same product or workspace, People only for a \
            real person, face, or call, or Mobile UI for a phone screen when that folder \
            exists and no closer product folder matches). Otherwise leave suggestedProject empty. Never invent \
            a new folder.
            Leave suggestedName empty only when the capture is truly unusable.
            """
        let metadata = promptMetadata(
            imageWidth: image.width,
            imageHeight: image.height,
            ocrText: ocrText,
            existingProjects: existingProjects
        )
        let preview = scaled(image, maxLongEdge: 1024) ?? image
        let ask = """
            \(metadata)

            Describe what this image is about. Do not use a phrase that appears as text \
            in the image. Copy an existing folder only when it clearly fits; otherwise \
            leave the project empty.
            """

        do {
            let session = LanguageModelSession(model: sessionModel(), instructions: instructions)
            let first = try await generate(session: session, image: preview, text: ask)
            if let suggestion = suggestion(from: first, ocrText: ocrText) {
                return splashFiling(suggestion, ocrText: ocrText, image: preview, existingProjects: existingProjects)
            }
            let retry = """
                The previous filename repeated text from the screen. Replace suggestedName \
                with a new 3–7 word description of what the image is about. Do not quote \
                any line from the image or the OCR.
                """
            let second = try await generate(session: session, image: nil, text: retry)
            guard let suggestion = suggestion(from: second, ocrText: ocrText, allowQuotedName: false) else {
                return nil
            }
            return splashFiling(suggestion, ocrText: ocrText, image: preview, existingProjects: existingProjects)
        } catch {
            return nil
        }
    }

    /// A full-bleed color graphic reads as one product on screen, but the model only gets
    /// text on iOS 26 and is told not to repeat it, so it copies some other folder and
    /// leaves the filename empty. Use the headline and the measured color instead.
    private static func splashFiling(
        _ suggestion: RenameSuggestion,
        ocrText: String,
        image: CGImage,
        existingProjects: [String]
    ) -> RenameSuggestion {
        guard let color = dominantColor(in: image), color.fraction >= 0.5 else { return suggestion }
        let words = OrganizeNaming.headlineWords(in: ocrText)
        guard !words.isEmpty else { return suggestion }
        let matched = existingProjects.first { project in
            words.contains { $0.caseInsensitiveCompare(project) == .orderedSame }
        }
        let proposed = suggestion.suggestedProject
        let conflicts = proposed.map { projectConflicts($0, with: words) } == true
        let project = matched ?? (conflicts ? words[0] : proposed)
        guard !suggestion.hasRename else {
            guard project != proposed else { return suggestion }
            return RenameSuggestion(
                suggestedName: suggestion.suggestedName,
                suggestedProject: project,
                confidence: suggestion.confidence
            )
        }
        var parts = words
        if let project, let first = parts.first, first.caseInsensitiveCompare(project) == .orderedSame {
            parts[0] = project
        }
        parts.append(color.name.capitalized)
        parts.append("Splash Art")
        let name = OrganizeLabels.sanitizedFilename(parts.joined(separator: " "))
        guard let name, OrganizeLabels.isStrongOrganizeFilename(name) else { return suggestion }
        return RenameSuggestion(suggestedName: name, suggestedProject: project, confidence: suggestion.confidence)
    }

    private static func projectConflicts(_ project: String, with words: [String]) -> Bool {
        let tokens = project.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let headline = Set(words.map { $0.lowercased() })
        return !tokens.isEmpty && headline.isDisjoint(with: tokens)
    }

    private static func dominantColor(in image: CGImage) -> (name: String, fraction: Double)? {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        let names = ["red", "orange", "yellow", "green", "teal", "blue", "purple", "pink"]
        let hueUpperBounds: [Double] = [15, 40, 65, 165, 195, 255, 290, 345]
        var counts = [Int](repeating: 0, count: names.count)
        let total = side * side
        for i in 0..<total {
            let r = Double(pixels[i * 4]) / 255
            let g = Double(pixels[i * 4 + 1]) / 255
            let b = Double(pixels[i * 4 + 2]) / 255
            let maxC = max(r, g, b)
            let delta = maxC - min(r, g, b)
            guard maxC > 0.2, delta / maxC > 0.35 else { continue }
            var hue: Double
            if maxC == r {
                hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == g {
                hue = 60 * ((b - r) / delta + 2)
            } else {
                hue = 60 * ((r - g) / delta + 4)
            }
            if hue < 0 { hue += 360 }
            counts[hueUpperBounds.firstIndex { hue < $0 } ?? 0] += 1
        }
        guard let best = counts.indices.max(by: { counts[$0] < counts[$1] }) else { return nil }
        return (names[best], Double(counts[best]) / Double(total))
    }

    private static func sessionModel() -> SystemLanguageModel {
        let general = SystemLanguageModel(useCase: .general)
        if case .available = general.availability {
            return general
        }
        return SystemLanguageModel(useCase: .contentTagging)
    }

    private static func generate(
        session: LanguageModelSession,
        image: CGImage?,
        text: String
    ) async throws -> LLMRenameAndProjectResult {
        if #available(iOS 27, *), let image {
            let response = try await session.respond(generating: LLMRenameAndProjectResult.self) {
                Attachment(image)
                text
            }
            return response.content
        }
        let response = try await session.respond(generating: LLMRenameAndProjectResult.self) {
            text
        }
        return response.content
    }

    private static func promptMetadata(
        imageWidth: Int,
        imageHeight: Int,
        ocrText: String,
        existingProjects: [String]
    ) -> String {
        var lines = ["The attached image is a screenshot or a still from a screen recording. Size: \(imageWidth)×\(imageHeight) px"]
        if !existingProjects.isEmpty {
            lines.append(
                "Existing project folders (copy one only if the capture belongs there; otherwise leave the project empty): " +
                existingProjects.prefix(40).joined(separator: ", ")
            )
        } else {
            lines.append("Existing project folders: (none — leave the project empty)")
        }
        if ocrText.isEmpty {
            lines.append("OCR text: (none detected). Do not invent a filename from nothing.")
        } else {
            lines.append(
                "OCR by vertical band, for spelling only. Do not copy these lines into the filename:\n\(ocrText.prefix(3_000))"
            )
        }
        return lines.joined(separator: "\n")
    }

    private static func suggestion(
        from result: LLMRenameAndProjectResult,
        ocrText: String,
        allowQuotedName: Bool = true
    ) -> RenameSuggestion? {
        let project = OrganizeLabels.sanitizedLabel(result.suggestedProject)
        var name = OrganizeLabels.sanitizedFilename(result.suggestedName)
        if let candidate = name, isQuotedScreenText(candidate, ocrText: ocrText) {
            if allowQuotedName { return nil }
            name = nil
        }
        let strongRename = name.map(OrganizeLabels.isStrongOrganizeFilename) == true
        guard project != nil || strongRename else { return nil }
        return RenameSuggestion(
            suggestedName: strongRename ? name : nil,
            suggestedProject: project,
            confidence: min(max(result.confidence, 0), 1)
        )
    }

    /// True when the filename is a line, or nearly a line, read off the screen.
    private static func isQuotedScreenText(_ name: String, ocrText: String) -> Bool {
        let nameKey = compact(name)
        guard nameKey.count >= 4 else { return false }
        for raw in ocrText.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("["), line.hasSuffix("]") { continue }
            let key = compact(line)
            guard key.count >= 4 else { continue }
            if key == nameKey || key.contains(nameKey) { return true }
            if nameKey.contains(key), Double(key.count) / Double(nameKey.count) >= 0.75 {
                return true
            }
        }
        return false
    }

    private static func compact(_ raw: String) -> String {
        raw.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func scaled(_ image: CGImage, maxLongEdge: Int) -> CGImage? {
        let width = image.width
        let height = image.height
        let longest = max(width, height)
        guard longest > maxLongEdge, longest > 0 else { return image }
        let scale = CGFloat(maxLongEdge) / CGFloat(longest)
        let newWidth = max(1, Int((CGFloat(width) * scale).rounded()))
        let newHeight = max(1, Int((CGFloat(height) * scale).rounded()))
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return context.makeImage()
    }
}
