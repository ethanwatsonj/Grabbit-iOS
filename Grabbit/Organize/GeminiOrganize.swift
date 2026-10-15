//
//  GeminiOrganize.swift
//  Grabbit
//
//  BYOK Gemini vision path. JPEG bytes stay on device unless the user runs
//  Auto Organize with Gemini selected.
//

import CoreGraphics
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

nonisolated enum GeminiOrganize {
    private static let logger = Logger(subsystem: "ewew.design.Grabbit.ios", category: "GeminiOrganize")

    /// Current Flash first. 2.0 Flash is retired, so trying it first only adds a failed round trip.
    private static let modelCandidates = [
        "gemini-2.5-flash",
        "gemini-2.5-flash-lite",
    ]

    static func suggestRenameAndProject(
        image: CGImage,
        ocrText: String,
        existingProjects: [String]
    ) async -> RenameSuggestion? {
        guard let apiKey = try? AIConnection.geminiAPIKey(), !apiKey.isEmpty else { return nil }
        guard let jpeg = jpegBase64(from: image) else { return nil }
        let prompt = buildPrompt(ocrText: ocrText, existingProjects: existingProjects)
        for modelID in modelCandidates {
            switch await requestSuggestion(
                modelID: modelID,
                apiKey: apiKey,
                prompt: prompt,
                jpegBase64: jpeg
            ) {
            case .suggestion(let suggestion):
                return suggestion
            case .tryNextModel:
                continue
            case .stop:
                return nil
            }
        }
        return nil
    }

    private enum Attempt {
        case suggestion(RenameSuggestion)
        case tryNextModel
        case stop
    }

    private static func requestSuggestion(
        modelID: String,
        apiKey: String,
        prompt: String,
        jpegBase64: String
    ) async -> Attempt {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(modelID):generateContent") else {
            return .tryNextModel
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.timeoutInterval = 20

        var generationConfig: [String: Any] = [
            "temperature": 0.2,
            "responseMimeType": "application/json",
            "responseSchema": [
                "type": "OBJECT",
                "properties": [
                    "suggestedName": [
                        "type": "STRING",
                        "description": "3–7 word filename from visible image content",
                    ],
                    "suggestedProject": [
                        "type": "STRING",
                        "description": "In-image product/brand/workspace when clear. People ONLY for real faces",
                    ],
                    "confidence": [
                        "type": "NUMBER",
                        "description": "Confidence from 0 to 1",
                    ],
                ],
                "required": ["suggestedName", "suggestedProject", "confidence"],
            ],
        ]
        if modelID.contains("2.5") {
            generationConfig["thinkingConfig"] = ["thinkingBudget": 0]
        }

        let body: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        [
                            "inline_data": [
                                "mime_type": "image/jpeg",
                                "data": jpegBase64,
                            ],
                        ],
                        ["text": prompt],
                    ],
                ],
            ],
            "generationConfig": generationConfig,
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .tryNextModel }
            guard (200...299).contains(http.statusCode) else {
                logger.error("Gemini \(modelID, privacy: .public) HTTP \(http.statusCode, privacy: .public)")
                if http.statusCode == 404 || http.statusCode == 400 { return .tryNextModel }
                return .stop
            }
            guard let suggestion = parseSuggestion(from: data) else { return .tryNextModel }
            return .suggestion(suggestion)
        } catch {
            logger.error("Gemini \(modelID, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return .stop
        }
    }

    private static func buildPrompt(ocrText: String, existingProjects: [String]) -> String {
        var lines: [String] = [
            """
            You help organize screenshots and screen recordings.
            Look at the attached image first. OCR below is only a secondary hint.
            Return JSON only with suggestedName, suggestedProject, and confidence.

            suggestedProject (when clear):
            - Name the product, client, brand, codebase, or workspace identity visible IN THE IMAGE.
            - If the image shows a clear product brand (large logo, CLI welcome, product name + version), that brand IS the project — even when the host app is a browser, IDE, camera roll, or another shell.
            - Prefer the ACTIVE / selected browser or app tab (filled, underlined, or highlighted) when that tab names the pictured product. Ignore inactive sibling tabs.
            - Example: tabs "Handwerkercenter" (active) and "Oslo Distr" (inactive) → suggestedProject = "Handwerkercenter".
            - Match an existing project folder ONLY when it clearly names the same product/workspace as the image. If unsure, propose a NEW name from the image (e.g. Droid, Factory, LovableBot) or leave empty — never default to an unrelated existing folder (including "People").
            - People project — ONLY when the image clearly shows real people: faces, portraits, video-call / meeting participants, or on-screen name overlays that identify a person. Suggest "People" (or a better existing people-related folder). Do NOT use People for product UIs, app directories, marketplaces, dashboards, code, company logos, or when the subject is a product/brand (e.g. LovableBot, Render, Linear). In those cases prefer the visible product/brand/workspace name from the image.
            - Never use sidebar/nav chrome (Back, Home, Settings) or in-app view titles alone (Design, Parts, Requirements, Simulation) as the project.
            - Never use host IDE chrome (Agents, Chat Session, New Chat, editor tabs) as the project when the pixels show a different product.

            suggestedName (filename, no extension):
            - Imagine renaming this screenshot in Files after looking at it.
            - Describe what is VISIBLE in the image (content / how-to / panel), not host chrome (Agents, New Chat Session, editor tabs) when that chrome is not the subject.
            - Write a short descriptive name: product/workspace context plus the main panel, selection, or subject (about 3–7 words, Title Case).
            - Real-person captures only: use the visible person name, scene, or call context (e.g. "Pam Ritzenthaler Video Call").
            - Good: "Handwerk Center Parts", "CLI Droid How To", "LovableBot Workflow", "Pam Ritzenthaler Video Call".
            - Bad: "Cursor Agents Chat Session", a single breadcrumb word like "Extension", lone view titles ("Design", "Parts"), inactive tabs, or the project name alone.
            - MUST differ from suggestedProject when both are filled. Never copy only one OCR line.

            Example for a Handwerkercenter Parts screen:
            suggestedProject = "Handwerkercenter"
            suggestedName = "Handwerk Center Parts"

            Example for a GitHub Apps / marketplace grid (Render, LovableBot, …):
            suggestedProject = "LovableBot" (or the clearest product/brand in frame)
            suggestedName = "LovableBot Workflow"
            (NOT suggestedProject = "People")

            Example for a face / person name-overlay call capture:
            suggestedProject = "People"
            suggestedName = "Pam Ritzenthaler Video Call"

            Leave fields empty only when the capture is truly unusable (blank, pure chrome, no readable subject). Usable product screens should name the product/brand; real-person captures may use People. Never echo schema words.
            """,
        ]
        if !existingProjects.isEmpty {
            lines.append(
                "Existing project folders (optional — match ONLY if the same product/workspace as the image; never pick People just because it is listed — only for real faces/portraits/call participants; otherwise propose a new name or leave empty): " +
                existingProjects.prefix(40).joined(separator: ", ")
            )
        }
        if !ocrText.isEmpty {
            lines.append("OCR by vertical band (secondary — trust the image over this):\n" + String(ocrText.prefix(3_000)))
        } else {
            lines.append("OCR text: (none detected)")
        }
        return lines.joined(separator: "\n")
    }

    private static func parseSuggestion(from data: Data) -> RenameSuggestion? {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let candidates = root["candidates"] as? [[String: Any]],
            let first = candidates.first,
            let content = first["content"] as? [String: Any],
            let parts = content["parts"] as? [[String: Any]]
        else { return nil }

        let text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let jsonPayload: Data?
        if let direct = trimmed.data(using: .utf8), (try? JSONSerialization.jsonObject(with: direct)) != nil {
            jsonPayload = direct
        } else if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start < end {
            jsonPayload = String(trimmed[start...end]).data(using: .utf8)
        } else {
            jsonPayload = nil
        }
        guard let payload = jsonPayload, let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            return nil
        }

        let project = OrganizeLabels.sanitizedLabel(json["suggestedProject"] as? String)
        let name = OrganizeLabels.sanitizedLabel(json["suggestedName"] as? String)
        let strongRename = name.map(OrganizeLabels.isStrongOrganizeFilename) == true
        guard project != nil || strongRename else { return nil }

        let confidence: Double
        if let number = json["confidence"] as? Double {
            confidence = number
        } else if let number = json["confidence"] as? Int {
            confidence = Double(number)
        } else if let number = json["confidence"] as? NSNumber {
            confidence = number.doubleValue
        } else {
            confidence = 0.7
        }
        return RenameSuggestion(
            suggestedName: name,
            suggestedProject: project,
            confidence: min(max(confidence, 0), 1)
        )
    }

    private static func jpegBase64(from image: CGImage) -> String? {
        let longEdge = max(image.width, image.height)
        let maxEdge = longEdge > 1600 ? 1280 : longEdge
        let scaled = scaled(image, maxLongEdge: maxEdge) ?? image
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let quality = longEdge > 1600 ? 0.72 : 0.82
        CGImageDestinationAddImage(dest, scaled, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (data as Data).base64EncodedString()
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
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return context.makeImage()
    }
}
