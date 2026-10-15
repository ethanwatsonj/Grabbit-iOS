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
        there: the same product or workspace, or People only for a real person, face, \
        or call. Otherwise return an empty string. Never invent a new folder. Never \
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
            unless that chrome is the subject. Do not return the folder name by itself.
            suggestedProject must be copied from the existing folder list only when the \
            capture clearly belongs there (same product or workspace, or People only for a \
            real person, face, or call). Otherwise leave suggestedProject empty. Never invent \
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
                return suggestion
            }
            let retry = """
                The previous filename repeated text from the screen. Replace suggestedName \
                with a new 3–7 word description of what the image is about. Do not quote \
                any line from the image or the OCR.
                """
            let second = try await generate(session: session, image: nil, text: retry)
            return suggestion(from: second, ocrText: ocrText, allowQuotedName: false)
        } catch {
            return nil
        }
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
        var name = OrganizeLabels.sanitizedLabel(result.suggestedName)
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
