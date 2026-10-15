//
//  AppleFMOrganize.swift
//  Grabbit
//
//  On-device Foundation Models path for Auto Organize.
//

import CoreGraphics
import Foundation
import FoundationModels

@Generable
struct LLMRenameAndProjectResult {
    @Guide(description: """
        3–7 word filename describing what the screenshot shows, as if renaming it \
        in Files: product/workspace context plus the main panel, selection, or \
        subject. Real-person captures only: use the visible person name, scene, \
        or call context. MUST differ from suggestedProject when both are filled. \
        Empty only when truly unusable. Never output filename, name, or title.
        """)
    var suggestedName: String

    @Guide(description: """
        Project or folder name. Prefer a clear in-image product brand. Otherwise \
        prefer the ACTIVE tab. Match an existing project name ONLY when it names \
        the same product. People ONLY for real faces, portraits, or call \
        participants. Empty only when truly unusable. Never output the word project.
        """)
    var suggestedProject: String

    @Guide(description: "Confidence from 0 to 1")
    var confidence: Double
}

nonisolated enum AppleFMOrganize {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel(useCase: .contentTagging).availability {
            return true
        }
        return false
    }

    static func suggestRenameAndProject(
        ocrText: String,
        imageWidth: Int,
        imageHeight: Int,
        existingProjects: [String]
    ) async -> RenameSuggestion? {
        guard isAvailable else { return nil }
        let instructions = """
            You help organize screenshots and screen recordings for a design annotation app.
            Auto Organize means suggesting a filename and a project folder.
            Prefer the ACTIVE tab or a clear in-image product brand over chrome.
            Never use sidebar labels such as Back, Home, Settings, Design, or Parts as the project.
            Use project "People" ONLY for real faces, portraits, or call participants.
            Leave fields empty only when the capture is truly unusable.
            """
        var lines = ["Screenshot signals. Image size: \(imageWidth)×\(imageHeight) px"]
        if !existingProjects.isEmpty {
            lines.append(
                "Existing project folders (match ONLY if the same product; People only for real faces): " +
                existingProjects.prefix(40).joined(separator: ", ")
            )
        }
        if ocrText.isEmpty {
            lines.append("OCR text: (none detected)")
        } else {
            lines.append("OCR by vertical band (top → bottom):\n\(ocrText.prefix(3_000))")
        }
        let metadata = lines.joined(separator: "\n")

        do {
            let session = LanguageModelSession(
                model: SystemLanguageModel(useCase: .contentTagging),
                instructions: instructions
            )
            let response = try await session.respond(generating: LLMRenameAndProjectResult.self) {
                """
                \(metadata)

                Suggest a project plus a DIFFERENT filename that describes the scene. \
                A strong filename alone is still useful when the project stays empty.
                """
            }
            return suggestion(from: response.content)
        } catch {
            return nil
        }
    }

    private static func suggestion(from result: LLMRenameAndProjectResult) -> RenameSuggestion? {
        let project = OrganizeLabels.sanitizedLabel(result.suggestedProject)
        let name = OrganizeLabels.sanitizedLabel(result.suggestedName)
        let strongRename = name.map(OrganizeLabels.isStrongOrganizeFilename) == true
        guard project != nil || strongRename else { return nil }
        return RenameSuggestion(
            suggestedName: name,
            suggestedProject: project,
            confidence: min(max(result.confidence, 0), 1)
        )
    }
}
