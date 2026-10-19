//
//  CaptureClassifier.swift
//  Grabbit
//
//  Order matches the Mac app: preferred AI (Gemini when the key is connected
//  and Settings prefers it, otherwise Apple FM), then OCR project + filename rules.
//

import CoreGraphics
import Foundation
import UIKit
import Vision

nonisolated enum CaptureClassifier {
    static func suggest(
        image: CGImage,
        existingProjects: [String],
        currentName: String,
        siblingNames: [String: [String]]
    ) async -> (suggestion: RenameSuggestion, fingerprint: String)? {
        let preferCloud = AIConnection.prefersEnhancedCloudOrganize
        let ocr = await recognizeText(in: image, accurate: !preferCloud)
        let phoneScreenshot = Self.isPhoneScreenshot(image)
        let fingerprint = CaptureDestinationMappingCache.fingerprint(from: ocr)
        if let cached = await CaptureDestinationMappingCache.shared.suggestion(for: fingerprint),
           !OrganizeNaming.cachedProjectConflictsWithOCR(
               productFolder: cached.suggestedProject ?? "",
               ocrText: ocr
           ),
           let snapped = OrganizeNaming.finalize(
               proposedProject: cached.suggestedProject,
               proposedName: cached.suggestedName,
               ocrText: ocr,
               existingProjects: existingProjects,
               currentName: currentName,
               siblingNames: siblingNames,
               confidence: cached.confidence,
               preferAIProposal: true,
               isPhoneScreenshot: phoneScreenshot
           ) {
            return (snapped, fingerprint)
        }

        if preferCloud {
            if let cloud = await GeminiOrganize.suggestRenameAndProject(
                image: image,
                ocrText: ocr,
                existingProjects: existingProjects
            ), let finalized = finalize(
                cloud,
                ocrText: ocr,
                existingProjects: existingProjects,
                currentName: currentName,
                siblingNames: siblingNames,
                preferAIProposal: true,
                isPhoneScreenshot: phoneScreenshot
            ) {
                return (finalized, fingerprint)
            }
        } else if AppleFMOrganize.isAvailable {
            if let llm = await AppleFMOrganize.suggestRenameAndProject(
                image: image,
                ocrText: ocr,
                existingProjects: existingProjects
            ), let finalized = finalize(
                llm,
                ocrText: ocr,
                existingProjects: existingProjects,
                currentName: currentName,
                siblingNames: siblingNames,
                preferAIProposal: true,
                allowUnmatchedProject: unmatchedHeadlineProject(llm, ocrText: ocr, existingProjects: existingProjects),
                isPhoneScreenshot: phoneScreenshot
            ) {
                return (finalized, fingerprint)
            }
            if let fallback = mobileUIFallback(
                ocrText: ocr,
                existingProjects: existingProjects,
                currentName: currentName,
                siblingNames: siblingNames,
                isPhoneScreenshot: phoneScreenshot
            ) {
                return (fallback, fingerprint)
            }
            return nil
        }

        if let rules = OrganizeNaming.finalize(
            proposedProject: nil,
            proposedName: nil,
            ocrText: ocr,
            existingProjects: existingProjects,
            currentName: currentName,
            siblingNames: siblingNames,
            confidence: 0.7,
            preferAIProposal: false,
            isPhoneScreenshot: phoneScreenshot
        ) {
            return (rules, fingerprint)
        }
        return nil
    }

    private static func finalize(
        _ suggestion: RenameSuggestion,
        ocrText: String,
        existingProjects: [String],
        currentName: String,
        siblingNames: [String: [String]],
        preferAIProposal: Bool,
        allowUnmatchedProject: Bool = false,
        isPhoneScreenshot: Bool = false
    ) -> RenameSuggestion? {
        guard suggestion.hasProject || suggestion.hasRename else { return nil }
        return OrganizeNaming.finalize(
            proposedProject: suggestion.suggestedProject,
            proposedName: suggestion.suggestedName,
            ocrText: ocrText,
            existingProjects: existingProjects,
            currentName: currentName,
            siblingNames: siblingNames,
            confidence: suggestion.confidence,
            preferAIProposal: preferAIProposal,
            allowUnmatchedProject: allowUnmatchedProject,
            isPhoneScreenshot: isPhoneScreenshot
        )
    }

    /// Phone screens with no closer folder land in an existing Mobile UI project.
    private static func mobileUIFallback(
        ocrText: String,
        existingProjects: [String],
        currentName: String,
        siblingNames: [String: [String]],
        isPhoneScreenshot: Bool
    ) -> RenameSuggestion? {
        guard isPhoneScreenshot,
              existingProjects.contains(where: { $0.caseInsensitiveCompare("Mobile UI") == .orderedSame })
        else { return nil }
        return OrganizeNaming.finalize(
            proposedProject: nil,
            proposedName: nil,
            ocrText: ocrText,
            existingProjects: existingProjects,
            currentName: currentName,
            siblingNames: siblingNames,
            confidence: 0.7,
            preferAIProposal: false,
            isPhoneScreenshot: true
        )
    }

    /// Full-bleed iPhone captures are about 19.5:9.
    static func isPhoneScreenshot(_ image: CGImage) -> Bool {
        let width = image.width
        let height = image.height
        guard width > 80, height > width else { return false }
        let ratio = Double(height) / Double(width)
        return (1.7...2.35).contains(ratio)
    }

    /// The headline names a product that is not a folder yet. Saving creates it.
    private static func unmatchedHeadlineProject(
        _ suggestion: RenameSuggestion,
        ocrText: String,
        existingProjects: [String]
    ) -> Bool {
        guard let project = suggestion.suggestedProject?.trimmingCharacters(in: .whitespacesAndNewlines),
              !project.isEmpty else { return false }
        if existingProjects.contains(where: { $0.caseInsensitiveCompare(project) == .orderedSame }) {
            return false
        }
        return OrganizeNaming.headlineWords(in: ocrText).contains {
            $0.caseInsensitiveCompare(project) == .orderedSame
        }
    }

    static func cgImage(for entry: LibraryEntry) -> CGImage? {
        if entry.isRecording {
            guard let thumb = entry.thumbnailURL else { return nil }
            return UIImage(contentsOfFile: thumb.path)?.cgImage
        }
        return UIImage(contentsOfFile: entry.fileURL.path)?.cgImage
    }

    /// Fast OCR when Gemini can see the image. Accurate OCR only for the on-device path,
    /// still without language correction, and always on a downscaled bitmap.
    private static func recognizeText(in image: CGImage, accurate: Bool) async -> String {
        let maxEdge = accurate ? 1600 : 960
        let source = scaled(image, maxLongEdge: maxEdge) ?? image
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let box = ResumeBox()
                let request = VNRecognizeTextRequest { request, _ in
                    struct OCRLine {
                        let text: String
                        let maxY: CGFloat
                        let minX: CGFloat
                    }
                    let lines = ((request.results as? [VNRecognizedTextObservation]) ?? []).compactMap { observation -> OCRLine? in
                        guard let text = observation.topCandidates(1).first?.string
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                              !text.isEmpty else { return nil }
                        return OCRLine(text: text, maxY: observation.boundingBox.maxY, minX: observation.boundingBox.minX)
                    }
                    .sorted { lhs, rhs in
                        if abs(lhs.maxY - rhs.maxY) > 0.015 { return lhs.maxY > rhs.maxY }
                        return lhs.minX < rhs.minX
                    }
                    guard !lines.isEmpty else {
                        box.resume(continuation, "")
                        return
                    }
                    var chrome: [String] = []
                    var upper: [String] = []
                    var body: [String] = []
                    var footer: [String] = []
                    for line in lines {
                        switch line.maxY {
                        case 0.82...: chrome.append(line.text)
                        case 0.55..<0.82: upper.append(line.text)
                        case 0.18..<0.55: body.append(line.text)
                        default: footer.append(line.text)
                        }
                    }
                    func section(_ title: String, _ values: [String]) -> String? {
                        guard !values.isEmpty else { return nil }
                        return "[\(title)]\n" + values.joined(separator: "\n")
                    }
                    let text = [
                        section("TOP_CHROME", chrome),
                        section("UPPER_CONTENT", upper),
                        section("BODY", body),
                        section("FOOTER", footer),
                    ].compactMap { $0 }.joined(separator: "\n\n")
                    box.resume(continuation, text)
                }
                request.recognitionLevel = accurate ? .accurate : .fast
                request.usesLanguageCorrection = false
                let handler = VNImageRequestHandler(cgImage: source, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    box.resume(continuation, "")
                }
            }
        }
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

private final class ResumeBox: @unchecked Sendable {
    private var resumed = false
    func resume(_ continuation: CheckedContinuation<String, Never>, _ value: String) {
        guard !resumed else { return }
        resumed = true
        continuation.resume(returning: value)
    }
}
