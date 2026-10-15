//
//  AIConnection.swift
//  Grabbit
//

import Foundation

nonisolated enum OrganizeAIProvider: String, CaseIterable, Identifiable, Sendable {
    case appleFM
    case gemini

    var id: String { rawValue }

    var settingsLabel: String {
        switch self {
        case .appleFM: return "Apple FM"
        case .gemini: return "Gemini"
        }
    }
}

nonisolated enum AIConnection {
    static let didChangeNotification = Notification.Name("AIConnectionDidChange")

    private static let keychainService = "ewew.design.Grabbit.ios.ai"
    private static let geminiAccount = "geminiAPIKey"
    private static let organizeProviderKey = "organizeAIProvider"

    static var isCloudConnected: Bool {
        (try? geminiAPIKey())?.isEmpty == false
    }

    static var preferredOrganizeProvider: OrganizeAIProvider {
        get {
            let raw = UserDefaults.standard.string(forKey: organizeProviderKey)
            return OrganizeAIProvider(rawValue: raw ?? "") ?? .gemini
        }
        set {
            guard newValue != preferredOrganizeProvider else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: organizeProviderKey)
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    static var prefersEnhancedCloudOrganize: Bool {
        isCloudConnected && preferredOrganizeProvider == .gemini
    }

    static func geminiAPIKey() throws -> String? {
        let raw = try KeychainStore.string(service: keychainService, account: geminiAccount)
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func connectGemini(apiKey: String) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try disconnectGemini()
            return
        }
        try KeychainStore.setString(trimmed, service: keychainService, account: geminiAccount)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    static func disconnectGemini() throws {
        try KeychainStore.setString(nil, service: keychainService, account: geminiAccount)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }
}
