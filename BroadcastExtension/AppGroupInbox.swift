//
//  AppGroupInbox.swift
//  Grabbit
//
//  Shared drop folder for the app, share extension, and broadcast upload extension.
//

import Foundation

enum AppGroupInbox {
    static let suiteID = "group.ewew.design.Grabbit.ios"
    static let recordMicrophoneKey = "recordMicrophone"

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suiteID)
    }

    static var capturesRoot: URL {
        let base = containerURL
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Captures", isDirectory: true)
    }

    static var inboxURL: URL {
        capturesRoot.appendingPathComponent("Inbox", isDirectory: true)
    }

    static var thumbnailsURL: URL {
        capturesRoot.appendingPathComponent("Thumbnails", isDirectory: true)
    }

    static var manifestURL: URL {
        capturesRoot.appendingPathComponent("manifest.json")
    }

    static var mappingsURL: URL {
        capturesRoot.appendingPathComponent("mappings.json")
    }

    static var recordMicrophone: Bool {
        get { UserDefaults(suiteName: suiteID)?.bool(forKey: recordMicrophoneKey) ?? false }
        set { UserDefaults(suiteName: suiteID)?.set(newValue, forKey: recordMicrophoneKey) }
    }

    static func prepareDirectories() {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: capturesRoot, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: inboxURL, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: thumbnailsURL, withIntermediateDirectories: true)
        publishInFilesApp()
    }

    /// Best-effort Files visibility: Documents/Captures points at the shared library.
    private static func publishInFilesApp() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let link = documents.appendingPathComponent("Captures", isDirectory: false)
        if FileManager.default.fileExists(atPath: link.path) { return }
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: capturesRoot)
    }

    static func makePartialRecordingURL() -> URL {
        prepareDirectories()
        let name = "Recording-\(UUID().uuidString).partial.mp4"
        return inboxURL.appendingPathComponent(name)
    }

    static func finalizeRecording(at partialURL: URL) {
        let finished = partialURL
            .deletingPathExtension()
            .deletingPathExtension()
            .appendingPathExtension("mp4")
        let destination = inboxURL.appendingPathComponent(finished.lastPathComponent)
        try? FileManager.default.moveItem(at: partialURL, to: destination)
    }

    static func copyIntoInbox(from source: URL, preferredExtension: String) throws -> URL {
        prepareDirectories()
        let ext = preferredExtension.isEmpty ? source.pathExtension : preferredExtension
        let destination = inboxURL.appendingPathComponent("Import-\(UUID().uuidString).\(ext)")
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }
}
