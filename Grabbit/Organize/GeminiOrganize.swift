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

    /// Flash-Lite first. 2.5 Flash 404s for projects that never used it; Google serves 3.x to new keys.
    private static let modelCandidates = [
        "gemini-3.5-flash-lite",
        "gemini-3.8-flash",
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
                        "description": "3–7 word Title Case filename of what the image or video still is about. Not the folder name alone.",
                    ],
                    "suggestedProject": [
                        "type": "STRING",
                        "description": "An existing folder name only when the capture clearly belongs there. Otherwise empty. Never invent a folder.",
                    ],
                    "confidence": [
                        "type": "NUMBER",
                        "description": "Confidence from 0 to 1",
                    ],
                ],
                "required": ["suggestedName", "suggestedProject", "confidence"],
            ],
        ]
        if let thinkingLevel = minimumThinkingLevel(for: modelID) {
            generationConfig["thinkingConfig"] = ["thinkingLevel": thinkingLevel]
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

    /// Lowest thinking the model allows. Gemini 3 has no off switch, and `thinkingBudget` is 2.5-only.
    /// Flash-Lite floors at minimal; Flash floors at low.
    private static func minimumThinkingLevel(for modelID: String) -> String? {
        if modelID.contains("flash-lite") { return "MINIMAL" }
        if modelID.contains("flash") { return "LOW" }
        return nil
    }

    private static func buildPrompt(ocrText: String, existingProjects: [String]) -> String {
        var lines: [String] = [
            """
            You help organize screenshots and screen recordings.
            The attached JPEG is the image, or a still from a screen recording. Look at it first. OCR below is only a secondary hint.
            Return JSON only with suggestedName, suggestedProject, and confidence.

            suggestedName (filename, no extension):
            - A short Title Case title of what the image or video still is about: the subject, scene, or on-screen content (about 3–7 words).
            - Ignore window chrome (sidebar, tabs, Agents, New Chat) unless that chrome is the subject.
            - Do not return the folder name by itself.
            - Never include "Screenshot", "Screenshots", or "Screen Recording" — name the subject, not the capture medium.
            - Good: "Kitchen Island Material Board", "Invoice Approval Flow", "Pam Ritzenthaler Video Call".
            - Bad: "Arc Windows Blue Screenshot", "Cursor Agents Chat Session", a single breadcrumb such as "Extension", lone view titles ("Design", "Parts"), or the folder name alone.
            - Leave empty only when the capture is truly unusable (blank, pure chrome, no readable subject).

            suggestedProject:
            - Copy one name from the existing folder list only when the capture clearly belongs there: the same product or workspace, or People only for a real person, face, or call.
            - When "Mobile UI" is an existing folder, use it for a phone screen (status bar, app, or mobile web page) if no closer product folder matches.
            - Otherwise return an empty string. Never invent a new folder. Never pick an unrelated folder just because it is listed.
            - Do not use People for product UIs, directories, marketplaces, dashboards, code, or logos.
            - Never use sidebar or nav chrome (Back, Home, Settings) or host IDE chrome (Agents, New Chat) as the project.

            Example when "Handwerkercenter" is an existing folder and the still shows that product's parts screen:
            suggestedProject = "Handwerkercenter"
            suggestedName = "Handwerk Center Parts"

            Example when no existing folder matches a marketplace grid:
            suggestedProject = ""
            suggestedName = "LovableBot Marketplace Listing"

            Example when "People" is an existing folder and the still shows a real person on a call:
            suggestedProject = "People"
            suggestedName = "Pam Ritzenthaler Video Call"

            Example when "Mobile UI" is an existing folder and the still is a phone screen for a product with no folder of its own:
            suggestedProject = "Mobile UI"
            suggestedName = "Arc Download Page"

            Never echo schema words.
            """,
        ]
        if !existingProjects.isEmpty {
            lines.append(
                "Existing project folders (copy one only if the capture belongs there; People only for a real person, face, or call; Mobile UI for a phone screen when no closer folder matches; otherwise leave the project empty): " +
                existingProjects.prefix(40).joined(separator: ", ")
            )
        } else {
            lines.append("Existing project folders: (none — leave suggestedProject empty)")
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
        let name = OrganizeLabels.sanitizedFilename(json["suggestedName"] as? String)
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
