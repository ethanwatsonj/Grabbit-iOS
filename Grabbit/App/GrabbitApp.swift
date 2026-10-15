//
//  GrabbitApp.swift
//  Grabbit
//

import SwiftUI

@main
struct GrabbitApp: App {
    @StateObject private var library = LibraryStore.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        DesignTokens.Typography.registerBundledFonts()
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        library.ingestInbox()
                        library.reload()
                    }
                }
        }
    }
}
