//
//  GrabbitApp.swift
//  Grabbit
//

import SwiftUI

@main
struct GrabbitApp: App {
    @StateObject private var library = LibraryStore.shared
    @StateObject private var experiments = ExperimentSettings.shared
    @StateObject private var dailyQueue = DailyQueueStore.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        DesignTokens.Typography.registerBundledFonts()
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .environmentObject(experiments)
                .environmentObject(dailyQueue)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        library.ingestInbox()
                        library.reload()
                    }
                }
        }
    }
}
