//
//  OrganizeNaming.swift
//  Grabbit
//
//  Project and filename reconciliation for Auto Organize: keep a descriptive
//  filename, and fill the project only when it matches an existing folder.
//

import Foundation

nonisolated enum OrganizeNaming {
    static func finalize(
        proposedProject: String?,
        proposedName: String?,
        ocrText: String,
        existingProjects: [String],
        currentName: String,
        siblingNames: [String: [String]],
        confidence: Double,
        preferAIProposal: Bool,
        allowUnmatchedProject: Bool = false,
        isPhoneScreenshot: Bool = false
    ) -> RenameSuggestion? {
        let resolvedProject = correctedPeopleProjectIfNeeded(
            proposedProject: proposedProject,
            proposedName: proposedName,
            ocrText: ocrText
        )
        let sceneSubject = preferAIProposal ? nil : extractScenePhrase(from: ocrText)
        let contentSubject = preferAIProposal ? nil : extractHeading(from: ocrText)
        let candidates = preferAIProposal
            ? (resolvedProject.flatMap { sanitized($0) }.map { [$0] } ?? [])
            : projectCandidates(seed: resolvedProject, heading: contentSubject)

        let reconciled = reconcileProject(
            proposed: resolvedProject,
            candidates: candidates,
            existingProjects: existingProjects,
            allowUnmatchedProject: allowUnmatchedProject
        )
        guard let project = preferredProject(
            reconciled: reconciled,
            existingProjects: existingProjects,
            ocrText: ocrText,
            isPhoneScreenshot: isPhoneScreenshot
        ) else {
            return renameOnlySuggestion(
                proposedName: proposedName,
                sceneSubject: sceneSubject,
                contentSubject: contentSubject,
                currentName: currentName,
                siblingNames: siblingNames,
                confidence: confidence
            )
        }

        let subject = preferredFilenameSubject(
            proposedName: proposedName,
            sceneSubject: sceneSubject,
            contentSubject: contentSubject,
            project: project
        )
        let uniqueName = subject.flatMap {
            uniqueCaptureBaseName(
                subject: $0,
                project: project,
                currentName: currentName,
                siblingNames: siblingNames
            )
        }
        guard uniqueName != nil || !project.isEmpty else { return nil }
        return RenameSuggestion(
            suggestedName: uniqueName,
            suggestedProject: project,
            confidence: confidence
        )
    }

    static func cachedProjectConflictsWithOCR(productFolder: String, ocrText: String) -> Bool {
        let brands = strongOCRBrandTokens(from: ocrText)
        guard !brands.isEmpty else { return false }
        let cached = significantTokens(productFolder)
        if cached.isEmpty { return false }
        if !brands.isDisjoint(with: cached) { return false }
        for brand in brands where brand.count >= 4 {
            if productFolder.localizedCaseInsensitiveContains(brand) { return false }
            for token in cached where token.count >= 4 {
                if brand.contains(token) || token.contains(brand) { return false }
            }
        }
        return true
    }

    // MARK: - Filename

    private static func renameOnlySuggestion(
        proposedName: String?,
        sceneSubject: String?,
        contentSubject: String?,
        currentName: String,
        siblingNames: [String: [String]],
        confidence: Double
    ) -> RenameSuggestion? {
        let subject = preferredFilenameSubject(
            proposedName: proposedName,
            sceneSubject: sceneSubject,
            contentSubject: contentSubject,
            project: ""
        )
        guard let subject, OrganizeLabels.isStrongOrganizeFilename(subject) else { return nil }
        guard let uniqueName = uniqueCaptureBaseName(
            subject: subject,
            project: "",
            currentName: currentName,
            siblingNames: siblingNames
        ) else { return nil }
        return RenameSuggestion(
            suggestedName: uniqueName,
            suggestedProject: nil,
            confidence: confidence
        )
    }

    private static func preferredFilenameSubject(
        proposedName: String?,
        sceneSubject: String?,
        contentSubject: String?,
        project: String
    ) -> String? {
        if let proposed = proposedName.flatMap({ sanitizedFilename($0) }),
           isStrongFilenameSuggestion(proposed, project: project) {
            return proposed
        }
        if let scene = sceneSubject.flatMap({ sanitizedFilename($0) }),
           isStrongFilenameSuggestion(scene, project: project) {
            return enrichedSceneFilename(scene: scene, project: project)
        }
        if let scene = sceneSubject.flatMap({ sanitizedFilename($0) }),
           !filenameEchoesProject(scene, project: project),
           !OrganizeLabels.isRejectedOrganizeLabel(scene) {
            let enriched = enrichedSceneFilename(scene: scene, project: project)
            if isStrongFilenameSuggestion(enriched, project: project) {
                return enriched
            }
        }
        if let content = contentSubject.flatMap({ sanitizedFilename($0) }),
           isStrongFilenameSuggestion(content, project: project) {
            return content
        }
        if let scene = sceneSubject.flatMap({ sanitizedFilename($0) }),
           !filenameEchoesProject(scene, project: project),
           !OrganizeLabels.isRejectedOrganizeLabel(scene),
           let readable = readableProjectPhrase(project) {
            let combined = sanitizedFilename("\(readable) \(scene)")
            if let combined, isStrongFilenameSuggestion(combined, project: project) {
                return combined
            }
        }
        return nil
    }

    private static func isStrongFilenameSuggestion(_ name: String, project: String) -> Bool {
        guard !OrganizeLabels.isRejectedOrganizeLabel(name) else { return false }
        guard !filenameEchoesProject(name, project: project) else { return false }
        return OrganizeLabels.isStrongOrganizeFilename(name)
    }

    private static func filenameEchoesProject(_ name: String, project: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = project.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !p.isEmpty else { return false }
        if n.caseInsensitiveCompare(p) == .orderedSame { return true }
        let nCompact = n.lowercased().filter { $0.isLetter || $0.isNumber }
        let pCompact = p.lowercased().filter { $0.isLetter || $0.isNumber }
        if !nCompact.isEmpty, nCompact == pCompact { return true }
        let nTokens = significantTokens(n)
        let pTokens = significantTokens(p)
        if !nTokens.isEmpty, nTokens == pTokens { return true }
        return false
    }

    private static func enrichedSceneFilename(scene: String, project: String) -> String {
        let sceneTokens = significantTokens(scene)
        let projectTokens = significantTokens(project)
        if !projectTokens.isEmpty, !sceneTokens.isDisjoint(with: projectTokens) {
            return scene
        }
        let wordCount = scene.split(whereSeparator: { $0.isWhitespace }).count
        if wordCount >= 3 { return scene }
        guard let readableProject = readableProjectPhrase(project) else { return scene }
        return sanitized("\(readableProject) \(scene)") ?? scene
    }

    private static func readableProjectPhrase(_ project: String) -> String? {
        let trimmed = project.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains(where: { $0.isWhitespace }) {
            return sanitized(trimmed)
        }
        if let split = splitCompoundProductName(trimmed) {
            return sanitized(split)
        }
        return sanitized(trimmed)
    }

    private static func splitCompoundProductName(_ raw: String) -> String? {
        var result = ""
        let chars = Array(raw)
        for (index, char) in chars.enumerated() {
            if index > 0, char.isUppercase, chars[index - 1].isLowercase {
                result.append(" ")
            }
            result.append(char)
        }
        if result != raw, result.contains(where: { $0.isWhitespace }) {
            return result
        }
        let lower = raw.lowercased()
        let suffixes = ["center", "centre", "studio", "lab", "labs", "app", "apps"]
        for suffix in suffixes where lower.count > suffix.count + 3 && lower.hasSuffix(suffix) {
            let head = String(raw.dropLast(suffix.count))
            let tail = String(raw.suffix(suffix.count))
            let titledTail = tail.prefix(1).uppercased() + tail.dropFirst().lowercased()
            let titledHead = head.prefix(1).uppercased() + head.dropFirst()
            return "\(titledHead) \(titledTail)"
        }
        return nil
    }

    private static func uniqueCaptureBaseName(
        subject: String,
        project: String,
        currentName: String,
        siblingNames: [String: [String]]
    ) -> String? {
        guard let base = sanitized(subject), !base.isEmpty else { return nil }
        let siblings = siblingNames[project.lowercased()] ?? []
        let unique = nextUniqueBaseName(base, among: siblings)
        if filenameMatchesCurrent(unique, currentName: currentName) { return nil }
        return unique
    }

    private static func nextUniqueBaseName(_ base: String, among siblings: [String]) -> String {
        let taken = Set(siblings.map { $0.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        let thumbnailPrefix = "\(base) thumbnail"
        let hasThumbnailFamily = siblings.contains {
            $0.localizedCaseInsensitiveCompare(thumbnailPrefix) == .orderedSame
                || $0.lowercased().hasPrefix(thumbnailPrefix.lowercased() + " ")
        }
        if hasThumbnailFamily {
            if !taken.contains(thumbnailPrefix.lowercased()) { return thumbnailPrefix }
            var n = 2
            while taken.contains("\(thumbnailPrefix) \(n)".lowercased()) { n += 1 }
            return "\(thumbnailPrefix) \(n)"
        }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    private static func filenameMatchesCurrent(_ suggested: String, currentName: String) -> Bool {
        let suggestedBase = (suggested as NSString).deletingPathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let currentBase = (currentName as NSString).deletingPathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return suggestedBase.caseInsensitiveCompare(currentBase) == .orderedSame
    }

    // MARK: - Project

    private static func projectCandidates(seed: String?, heading: String?) -> [String] {
        var result: [String] = []
        func append(_ raw: String?) {
            guard let name = raw.flatMap({ sanitized($0) }),
                  !OrganizeLabels.isRejectedOrganizeLabel(name),
                  !result.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
            result.append(name)
        }
        append(seed)
        append(heading)
        return result
    }

    private static let projectMatchThreshold = 0.75

    private static func reconcileProject(
        proposed: String?,
        candidates: [String],
        existingProjects: [String],
        allowUnmatchedProject: Bool
    ) -> String? {
        var ordered: [String] = []
        if let proposed = proposed.flatMap({ sanitized($0) }),
           !OrganizeLabels.isRejectedOrganizeLabel(proposed) {
            ordered.append(proposed)
        }
        for candidate in candidates where !ordered.contains(where: {
            $0.caseInsensitiveCompare(candidate) == .orderedSame
        }) {
            ordered.append(candidate)
        }

        var bestExisting: (name: String, score: Double)?
        for candidate in ordered {
            if let match = bestExistingProjectMatch(for: candidate, in: existingProjects) {
                if bestExisting == nil || match.score > bestExisting!.score {
                    bestExisting = match
                }
            }
        }
        if let bestExisting, bestExisting.score >= projectMatchThreshold {
            return bestExisting.name
        }
        if allowUnmatchedProject, let proposed = ordered.first {
            return proposed
        }
        return nil
    }

    /// An existing Mobile UI folder wins for a phone screen when nothing closer already matches.
    private static func preferredProject(
        reconciled: String?,
        existingProjects: [String],
        ocrText: String,
        isPhoneScreenshot: Bool
    ) -> String? {
        if let reconciled,
           existingProjects.contains(where: { $0.caseInsensitiveCompare(reconciled) == .orderedSame }) {
            return reconciled
        }
        if let mobile = existingProjects.first(where: { $0.caseInsensitiveCompare("Mobile UI") == .orderedSame }),
           isPhoneScreenshot || ocrHasPhoneStatusBar(ocrText),
           !ocrLooksLikePersonCapture(ocrText) {
            return mobile
        }
        return reconciled
    }

    /// A clock in the top band is the status bar on a phone screenshot.
    private static func ocrHasPhoneStatusBar(_ ocrText: String) -> Bool {
        let bands = parseOCRBands(ocrText)
        let top = bands.topChrome.isEmpty ? Array(bands.unbanded.prefix(4)) : bands.topChrome
        let text = top.joined(separator: " ")
        return text.range(of: #"\b(?:[01]?\d|2[0-3]):[0-5]\d\b"#, options: .regularExpression) != nil
    }

    /// Short headline lines from the top of the screen, in order, with chrome words removed.
    /// "ARC IS ON" / "WINDOWS*" becomes ["Arc", "Windows"].
    static func headlineWords(in ocrText: String) -> [String] {
        let bands = parseOCRBands(ocrText)
        let source = bands.topChrome + bands.upperContent
        let lines = source.isEmpty ? bands.unbanded : source
        var words: [String] = []
        let skipped: Set<String> = matchTokenStopwords.union(["is", "are", "was", "be"])
        for line in lines {
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count <= 5, line.count <= 40 else { continue }
            for part in parts {
                let cleaned = part.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
                guard cleaned.count >= 2 else { continue }
                let lower = cleaned.lowercased()
                if skipped.contains(lower) || OrganizeLabels.isChromeToken(lower) { continue }
                if cleaned.allSatisfy(\.isNumber) { continue }
                let titled = cleaned == cleaned.uppercased()
                    ? cleaned.prefix(1).uppercased() + cleaned.dropFirst().lowercased()
                    : cleaned
                if words.contains(where: { $0.caseInsensitiveCompare(titled) == .orderedSame }) { continue }
                words.append(titled)
                if words.count == 2 { return words }
            }
        }
        return words
    }

    private static func bestExistingProjectMatch(
        for candidate: String,
        in existingProjects: [String]
    ) -> (name: String, score: Double)? {
        var best: (name: String, score: Double)?
        for existing in existingProjects {
            let score = projectMatchScore(candidate, existing: existing)
            guard score >= projectMatchThreshold else { continue }
            if best == nil || score > best!.score {
                best = (existing, score)
            }
        }
        return best
    }

    private static let matchTokenStopwords: Set<String> = [
        "the", "a", "an", "and", "or", "of", "for", "to", "in", "on", "at",
        "app", "apps", "page", "site", "web", "www",
    ]

    private static func significantTokens(_ name: String) -> Set<String> {
        let parts = name.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { token in
                token.count >= 2
                    && !matchTokenStopwords.contains(token)
                    && !OrganizeLabels.isChromeToken(token)
            }
        return Set(parts)
    }

    private static func projectMatchScore(_ candidate: String, existing: String) -> Double {
        let c = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        let e = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty, !e.isEmpty else { return 0 }
        if c.caseInsensitiveCompare(e) == .orderedSame { return 1.0 }
        let shorter = min(c.count, e.count)
        let longer = max(c.count, e.count)
        if shorter >= 4,
           e.localizedCaseInsensitiveContains(c) || c.localizedCaseInsensitiveContains(e) {
            return 0.72 + 0.25 * (Double(shorter) / Double(longer))
        }
        let ct = significantTokens(c)
        let et = significantTokens(e)
        guard !ct.isEmpty, !et.isEmpty else { return 0 }
        let overlap = ct.intersection(et)
        guard !overlap.isEmpty else { return 0 }
        let ratio = Double(overlap.count) / Double(max(ct.count, et.count))
        if overlap.contains(where: { $0.count >= 4 }) || overlap.count >= 2 {
            return 0.55 + 0.4 * ratio
        }
        return 0
    }

    private static func sanitized(_ raw: String?) -> String? {
        OrganizeLabels.sanitizedLabel(raw)
    }

    private static func sanitizedFilename(_ raw: String?) -> String? {
        OrganizeLabels.sanitizedFilename(raw)
    }

    // MARK: - People vs product

    private static func isPeopleOrganizeProject(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if lower == "people" || lower == "persons" || lower == "person" { return true }
        return lower.hasPrefix("people ") || lower.hasSuffix(" people")
    }

    private static func correctedPeopleProjectIfNeeded(
        proposedProject: String?,
        proposedName: String?,
        ocrText: String
    ) -> String? {
        guard let proposed = proposedProject.flatMap({ sanitized($0) }),
              isPeopleOrganizeProject(proposed) else {
            return proposedProject
        }
        if ocrLooksLikePersonCapture(ocrText) { return proposed }
        if let brand = preferredProductProjectFromOCR(ocrText) ?? brandProjectFromFilename(proposedName) {
            return brand
        }
        if ocrLooksLikeProductDirectory(ocrText) || !strongOCRBrandTokens(from: ocrText).isEmpty {
            return nil
        }
        return proposed
    }

    private static func ocrLooksLikePersonCapture(_ ocrText: String) -> Bool {
        let lower = ocrText.lowercased()
        let personCues = [
            "video call", "facetime", "face time", "zoom meeting", "zoom call",
            "google meet", "microsoft teams", "teams call", "portrait", "selfie",
            "headshot", "profile photo", "participants", "you're muted",
            "camera off", "turn on camera", "leave call", "end call",
        ]
        return personCues.contains { lower.contains($0) }
    }

    private static func ocrLooksLikeProductDirectory(_ ocrText: String) -> Bool {
        let lower = ocrText.lowercased()
        let strongCues = [
            "github apps", "chrome web store", "app store", "recently added",
            "marketplace", "verified publisher", "install app", "continuous integration",
        ]
        if strongCues.contains(where: { lower.contains($0) }) { return true }
        let softCues = ["recommended", "extensions", "ci/cd"]
        let softHits = softCues.filter { lower.contains($0) }.count
        let brands = strongOCRBrandTokens(from: ocrText)
        if softHits >= 1 && brands.count >= 2 { return true }
        return brands.count >= 3
    }

    private static func preferredProductProjectFromOCR(_ ocrText: String) -> String? {
        guard !ocrText.isEmpty else { return nil }
        let bands = parseOCRBands(ocrText)
        let pools = bands.topChrome.prefix(8) + bands.upperContent.prefix(16) + bands.body.prefix(12)
        for line in pools {
            if let phrase = productPhraseDetails(from: line)?.phrase,
               let cleaned = sanitized(phrase),
               !OrganizeLabels.isRejectedOrganizeLabel(cleaned),
               !isPeopleOrganizeProject(cleaned) {
                return cleaned
            }
        }
        if let heading = extractHeading(from: ocrText),
           let cleaned = sanitized(heading),
           !OrganizeLabels.isRejectedOrganizeLabel(cleaned),
           !isPeopleOrganizeProject(cleaned) {
            return cleaned
        }
        return nil
    }

    private static func brandProjectFromFilename(_ proposedName: String?) -> String? {
        guard let name = proposedName.flatMap({ sanitized($0) }) else { return nil }
        let words = name.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let first = words.first,
              let cleaned = sanitized(first),
              cleaned.count >= 3,
              !OrganizeLabels.isRejectedOrganizeLabel(cleaned),
              !isPeopleOrganizeProject(cleaned) else { return nil }
        let hasInternalCap = first.dropFirst().contains { $0.isUppercase }
        let isCompound = first.count >= 6 && hasInternalCap
        let isTitleCaseProduct = first.first?.isUppercase == true && first.count >= 5
        guard isCompound || isTitleCaseProduct else { return nil }
        return cleaned
    }

    private static func strongOCRBrandTokens(from ocrText: String) -> Set<String> {
        guard !ocrText.isEmpty else { return [] }
        var tokens = Set<String>()
        if let heading = extractHeading(from: ocrText) {
            tokens.formUnion(significantTokens(heading))
        }
        let bands = parseOCRBands(ocrText)
        let pools = bands.topChrome.prefix(8) + bands.upperContent.prefix(12) + bands.body.prefix(8)
        for line in pools {
            if let phrase = productPhraseDetails(from: line)?.phrase {
                tokens.formUnion(significantTokens(phrase))
            }
        }
        return tokens.filter { $0.count >= 3 && !OrganizeLabels.isChromeToken($0) }
    }

    // MARK: - OCR phrases

    private static func extractScenePhrase(from ocrText: String) -> String? {
        let bands = parseOCRBands(ocrText)
        for pool in [bands.upperContent, bands.body, bands.unbanded] {
            if let phrase = firstGoodScenePhrase(in: pool) { return phrase }
        }
        return nil
    }

    private static func firstGoodScenePhrase(in lines: [String]) -> String? {
        var bestMulti: (phrase: String, score: Double)?
        for line in lines {
            let cleaned = sceneLineForFilename(line)
            guard let cleaned, isPlausibleHeadingLine(cleaned) else { continue }
            guard let extracted = productPhraseDetails(from: cleaned, maxWords: 6) else { continue }
            let phrase = extracted.phrase
            let wordCount = phrase.split(whereSeparator: { $0.isWhitespace }).count
            guard wordCount >= 2, OrganizeLabels.isStrongOrganizeFilename(phrase) else { continue }
            let score = Double(min(cleaned.count, 100))
                + (wordCount >= 3 ? 20 : 0)
                + (extracted.fromHeadline ? 5 : 15)
            if bestMulti == nil || score > bestMulti!.score {
                bestMulti = (phrase, score)
            }
        }
        return bestMulti?.phrase
    }

    private static func sceneLineForFilename(_ line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.contains(">") {
            let parts = text
                .components(separatedBy: ">")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            text = parts.last ?? text
        }
        return text.isEmpty ? nil : text
    }

    private static func extractHeading(from ocrText: String) -> String? {
        let bands = parseOCRBands(ocrText)
        if let phrase = firstGoodChromePhrase(in: bands.topChrome) { return phrase }
        if let phrase = firstGoodProductPhrase(in: bands.upperContent) { return phrase }
        if let phrase = firstGoodProductPhrase(in: bands.body) { return phrase }
        if let phrase = firstGoodProductPhrase(in: bands.unbanded) { return phrase }
        return nil
    }

    private static func firstGoodChromePhrase(in lines: [String]) -> String? {
        for line in lines {
            guard isPlausibleHeadingLine(line) else { continue }
            guard let extracted = productPhraseDetails(from: line) else { continue }
            let phrase = extracted.phrase
            guard !OrganizeLabels.isRejectedOrganizeLabel(phrase), phrase.count >= 4 else { continue }
            return phrase
        }
        return nil
    }

    private struct OCRBands {
        var topChrome: [String] = []
        var upperContent: [String] = []
        var body: [String] = []
        var footer: [String] = []
        var unbanded: [String] = []
    }

    private static func parseOCRBands(_ ocrText: String) -> OCRBands {
        var bands = OCRBands()
        var current: WritableKeyPath<OCRBands, [String]>?
        var sawBandLabel = false
        for raw in ocrText.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                sawBandLabel = true
                switch line.uppercased() {
                case "[TOP_CHROME]": current = \.topChrome
                case "[UPPER_CONTENT]": current = \.upperContent
                case "[BODY]": current = \.body
                case "[FOOTER]": current = \.footer
                default: current = nil
                }
                continue
            }
            if let current {
                bands[keyPath: current].append(line)
            } else if !sawBandLabel {
                bands.unbanded.append(line)
            }
        }
        return bands
    }

    private static func firstGoodProductPhrase(in lines: [String]) -> String? {
        var bestMulti: (phrase: String, score: Double)?
        var singleWordFallback: String?
        for line in lines {
            guard isPlausibleHeadingLine(line) else { continue }
            guard let extracted = productPhraseDetails(from: line) else { continue }
            let wordCount = extracted.phrase.split(whereSeparator: { $0.isWhitespace }).count
            let score = Double(min(line.count, 100))
                + (extracted.fromHeadline ? 50 : 0)
                + (wordCount >= 2 ? 10 : 0)
            if wordCount >= 2 {
                if bestMulti == nil || score > bestMulti!.score {
                    bestMulti = (extracted.phrase, score)
                }
            } else if singleWordFallback == nil,
                      extracted.phrase.count >= 4,
                      !OrganizeLabels.isRejectedOrganizeLabel(extracted.phrase) {
                singleWordFallback = extracted.phrase
            }
        }
        return bestMulti?.phrase ?? singleWordFallback
    }

    private static func isPlausibleHeadingLine(_ line: String) -> Bool {
        guard line.count >= 3, line.count <= 120 else { return false }
        if line.hasPrefix("["), line.hasSuffix("]") { return false }
        if OrganizeLabels.isRejectedOrganizeLabel(line) { return false }
        if line.rangeOfCharacter(from: .decimalDigits) != nil, line.count < 8 { return false }
        return true
    }

    private static let headlineContinuationWords: Set<String> = [
        "reimagines", "reimagine", "brings", "bring", "is", "are", "was", "were",
        "with", "for", "that", "which", "who", "introduces", "introducing",
        "presents", "features", "using", "via", "from", "into", "and", "the",
        "a", "an", "to", "of", "in", "on", "at", "by", "as",
    ]

    private static func productPhraseDetails(
        from line: String,
        maxWords: Int = 4
    ) -> (phrase: String, fromHeadline: Bool)? {
        let words = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return nil }
        var taken: [String] = []
        var hitContinuation = false
        for word in words {
            let cleaned = word.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            guard !cleaned.isEmpty else { continue }
            let lower = cleaned.lowercased()
            if taken.isEmpty {
                if OrganizeLabels.isChromeToken(lower) { return nil }
                taken.append(cleaned)
                continue
            }
            if headlineContinuationWords.contains(lower) {
                hitContinuation = true
                break
            }
            taken.append(cleaned)
            if taken.count >= maxWords { break }
        }
        guard !taken.isEmpty else { return nil }
        let phrase = taken.joined(separator: " ")
        if OrganizeLabels.isRejectedOrganizeLabel(phrase) { return nil }
        guard let sanitized = sanitized(phrase) else { return nil }
        return (sanitized, hitContinuation || line.count >= 40)
    }
}
