//
//  SettingsView.swift
//  Grabbit
//

import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var experiments: ExperimentSettings
    @State private var provider = AIConnection.preferredOrganizeProvider
    @State private var apiKey = ""
    @State private var connected = AIConnection.isCloudConnected
    @State private var appleAvailable = AppleFMOrganize.isAvailable
    @State private var status = ""
    @State private var folderMessage = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxl) {
                    icloudSection
                    photosSection
                    autoOrganizeSection
                    testingSection
                    designSection
                }
                .padding(DesignTokens.Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(DesignTokens.Color.background)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: provider) { _, newValue in
                AIConnection.preferredOrganizeProvider = newValue
            }
        }
    }

    private var autoOrganizeSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionHeader("Tidy")

            providerRow(.appleFM) { appleFMStatus }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                providerRow(.gemini) { EmptyView() }

                if provider == .gemini {
                    SecureField("", text: $apiKey, prompt: Text(""))
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, DesignTokens.Spacing.md)
                        .padding(.vertical, DesignTokens.Spacing.sm)
                        .background(alignment: .leading) {
                            if apiKey.isEmpty {
                                Text("Gemini API key")
                                    .font(DesignTokens.Typography.font(size: 16, weight: .regular))
                                    .foregroundStyle(DesignTokens.Color.textSecondary)
                                    .padding(.horizontal, DesignTokens.Spacing.md)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityLabel("Gemini API key")
                        .overlay {
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                                .strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
                        }

                    HStack(spacing: DesignTokens.Spacing.md) {
                        Button(connected ? "Update key" : "Save key") {
                            saveKey()
                        }
                        .buttonStyle(GrabbitButtonStyle(prominent: true))

                        if connected {
                            Button("Remove key", role: .destructive) {
                                try? AIConnection.disconnectGemini()
                                connected = false
                                apiKey = ""
                                status = "Gemini disconnected."
                            }
                            .buttonStyle(GrabbitButtonStyle())
                        }
                    }

                    if !status.isEmpty {
                        Text(status)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(DesignTokens.Color.textSecondary)
                    }
                }
            }

            NavigationLink {
                TidyEngineView()
            } label: {
                HStack {
                    Text("How Tidy works")
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                    Spacer(minLength: DesignTokens.Spacing.sm)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                }
            }
        }
    }

    private var icloudSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionHeader("iCloud folder")
            if let name = library.attachedFolderName {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    Text(name)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: DesignTokens.Spacing.sm)
                    Menu {
                        Button("Refresh Contents") {
                            library.refreshAttachedFolder()
                        }
                        .disabled(library.isRefreshingAttachedFolder)
                        Button("Remove Folder", role: .destructive) {
                            library.detachAttachedFolder()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(DesignTokens.Color.textSecondary)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Folder actions")
                }
            } else {
                Button("Attach iCloud folder") {
                    AttachedLibraryFolder.presentPicker { url in
                        do {
                            try AttachedLibraryFolder.attach(url)
                            library.refreshAttachedFolder()
                        } catch {
                            folderMessage = "Could not attach that folder."
                        }
                    }
                }
                .buttonStyle(GrabbitButtonStyle())
            }
            if library.isRefreshingAttachedFolder {
                progressRow("Importing…")
            } else if !library.attachedFolderStatus.isEmpty {
                Text(library.attachedFolderStatus)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
            } else if !folderMessage.isEmpty {
                Text(folderMessage)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
            }
            sectionFooter("Images and videos are copied into the library. The first folder level becomes a project. New files are picked up the next time you open Grabbit. Projects you create, and the captures assigned to them, are copied back into this folder.")
        }
    }

    private var photosSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionHeader("Photos")
            Toggle("Show screenshots", isOn: showScreenshots)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .tint(DesignTokens.Color.primary)
            if library.isRefreshingPhotoScreenshots {
                progressRow("Importing…")
            } else if !library.photoScreenshotsStatus.isEmpty {
                Text(library.photoScreenshotsStatus)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
            }
        }
    }

    private var testingSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionHeader("Testing")
            ForEach(TidyMode.allCases) { mode in
                optionRow(label: mode.settingsLabel, selected: experiments.tidyMode == mode) {
                    experiments.tidyMode = mode
                }
            }
            sectionFooter("Suggestions are still reviewed before anything is saved.")

            sectionHeader("Annotation toolbar")
            ForEach(ImageToolbarMode.allCases) { mode in
                optionRow(label: mode.settingsLabel, selected: experiments.imageToolbarMode == mode) {
                    experiments.imageToolbarMode = mode
                }
            }
            sectionFooter("Drag mode places text, stickers, and spotlights onto the image. Tap a placed mark again to edit it.")
        }
    }

    private func optionRow(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.md) {
                Text(label)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                Spacer(minLength: DesignTokens.Spacing.sm)
                radioIndicator(selected: selected)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func libraryHeaderRow(_ style: LibraryHeaderStyle) -> some View {
        let selected = experiments.libraryHeaderStyle == style
        return Button {
            experiments.libraryHeaderStyle = style
        } label: {
            HStack(spacing: DesignTokens.Spacing.md) {
                Text(style.settingsLabel)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                Spacer(minLength: DesignTokens.Spacing.sm)
                radioIndicator(selected: selected)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.settingsLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func radioIndicator(selected: Bool) -> some View {
        // One step darker than primary so the selected ring reads on the light settings surface.
        let selectedColor = Color(hex: DesignTokens.Palette.blue[3])
        return ZStack {
            Circle()
                .fill(selected ? selectedColor : Color.clear)
            Circle()
                .strokeBorder(
                    selected ? selectedColor : DesignTokens.Color.textSecondary.opacity(0.45),
                    lineWidth: 1.5
                )
            if selected {
                Circle()
                    .fill(Color.white)
                    .frame(width: 8, height: 8)
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }

    private var designSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
            sectionHeader("Design")
            sectionHeader("Library layout")
            ForEach(LibraryLayout.allCases) { layout in
                optionRow(label: layout.settingsLabel, selected: experiments.libraryLayout == layout) {
                    experiments.libraryLayout = layout
                }
            }
            sectionFooter("List keeps a thumbnail, project, and file name on each row. Projects shows fanned cards you open into a nested project. Grid stays the default.")
            sectionHeader("Library header")
            ForEach(LibraryHeaderStyle.allCases) { style in
                libraryHeaderRow(style)
            }
            NavigationLink {
                ComponentsView()
            } label: {
                HStack {
                    Text("Components")
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Color.textPrimary)
                    Spacer(minLength: DesignTokens.Spacing.sm)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DesignTokens.Color.textSecondary)
                }
            }
        }
    }

    private var appleFMStatus: some View {
        Text(appleAvailable ? "Available" : "Unavailable")
            .font(DesignTokens.Typography.caption)
            .foregroundStyle(DesignTokens.Color.textSecondary)
    }

    private func providerRow<Trailing: View>(
        _ item: OrganizeAIProvider,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        Button {
            provider = item
        } label: {
            HStack(spacing: DesignTokens.Spacing.md) {
                Text(item.settingsLabel)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                Spacer(minLength: DesignTokens.Spacing.sm)
                trailing()
                radioIndicator(selected: provider == item)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.settingsLabel)
        .accessibilityAddTraits(provider == item ? .isSelected : [])
    }

    private func progressRow(_ title: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            ProgressView()
            Text(title)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Color.textSecondary)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(DesignTokens.Typography.font(size: 12, weight: .medium))
            .foregroundStyle(DesignTokens.Color.textSecondary)
    }

    private func sectionFooter(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.caption)
            .foregroundStyle(DesignTokens.Color.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var showScreenshots: Binding<Bool> {
        Binding(
            get: { library.showPhotoScreenshots },
            set: { library.setShowPhotoScreenshots($0) }
        )
    }

    private func saveKey() {
        do {
            try AIConnection.connectGemini(apiKey: apiKey)
            connected = AIConnection.isCloudConnected
            status = connected ? "Gemini connected." : "Enter a key to connect Gemini."
            apiKey = ""
        } catch {
            status = "Could not save the key."
        }
    }
}
