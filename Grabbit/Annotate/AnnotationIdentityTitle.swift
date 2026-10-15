//
//  AnnotationIdentityTitle.swift
//  Grabbit
//

import SwiftUI

struct AnnotationIdentityTitle: View {
    @EnvironmentObject private var library: LibraryStore
    let entryID: UUID
    var onEdit: () -> Void

    private var entry: LibraryEntry? {
        library.entry(id: entryID)
    }

    var body: some View {
        Button(action: onEdit) {
            VStack(alignment: .leading, spacing: 0) {
                Text(entry?.projectTag?.name ?? "No project")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .lineLimit(1)
                Text(entry?.displayName ?? "Untitled")
                    .font(DesignTokens.Typography.button)
                    .foregroundStyle(DesignTokens.Color.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit details")
    }
}

struct CaptureIdentityDrawer: View {
    @EnvironmentObject private var library: LibraryStore
    let entryID: UUID
    var onClose: () -> Void

    @State private var project = ""
    @State private var name = ""
    @State private var showOrganize = false
    @State private var organizeBaselineName = ""
    @State private var organizeBaselineProject = ""
    @FocusState private var nameFocused: Bool

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
            Text("Edit details")
                .font(DesignTokens.Typography.title)
                .foregroundStyle(DesignTokens.Color.textPrimary)

            projectField
            nameField

            Button("Auto Organize", action: beginOrganize)
                .buttonStyle(GrabbitButtonStyle(fillsWidth: true))

            HStack(spacing: DesignTokens.Spacing.sm) {
                Button("Cancel", action: onClose)
                    .buttonStyle(GrabbitButtonStyle(fillsWidth: true))
                Button("Save", action: save)
                    .buttonStyle(GrabbitButtonStyle(prominent: true, fillsWidth: true))
                    .disabled(!canSave)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.top, DesignTokens.Spacing.xl)
        .padding(.bottom, DesignTokens.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DesignTokens.Color.surface.ignoresSafeArea(edges: .bottom))
        .sheet(isPresented: $showOrganize, onDismiss: refreshAfterOrganize) {
            OrganizeSheet(entryID: entryID)
        }
        .onAppear(perform: load)
    }

    private var projectField: some View {
        let options = library.projectNames.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        return HStack(spacing: 0) {
            Image(systemName: "folder.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textSecondary)
                .padding(.leading, DesignTokens.Spacing.md)
                .accessibilityHidden(true)

            TextField("No project", text: $project)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .onSubmit { nameFocused = true }
                .padding(.leading, DesignTokens.Spacing.sm)
                .padding(.trailing, DesignTokens.Spacing.xs)
                .accessibilityLabel("Project")

            Rectangle()
                .fill(DesignTokens.Color.separator)
                .frame(width: 1, height: 18)
                .accessibilityHidden(true)

            Menu {
                Button("No project") { project = "" }
                if !options.isEmpty {
                    Divider()
                }
                ForEach(options, id: \.self) { option in
                    Button(option) { project = option }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DesignTokens.Color.textSecondary)
                    .frame(width: 40, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Choose project")
        }
        .fieldChrome()
    }

    private var nameField: some View {
        TextField("Name", text: $name)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Color.textPrimary)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .focused($nameFocused)
            .submitLabel(.done)
            .onSubmit(save)
            .padding(.horizontal, DesignTokens.Spacing.md)
            .fieldChrome()
            .accessibilityLabel("File name")
    }

    private func load() {
        let entry = library.entry(id: entryID)
        project = entry?.projectTag?.name ?? ""
        name = entry?.displayName ?? ""
        nameFocused = true
    }

    private func beginOrganize() {
        let entry = library.entry(id: entryID)
        organizeBaselineName = entry?.displayName ?? ""
        organizeBaselineProject = entry?.projectTag?.name ?? ""
        nameFocused = false
        showOrganize = true
    }

    private func refreshAfterOrganize() {
        guard let entry = library.entry(id: entryID) else { return }
        let nextName = entry.displayName
        let nextProject = entry.projectTag?.name ?? ""
        if nextName != organizeBaselineName {
            name = nextName
        }
        if nextProject.caseInsensitiveCompare(organizeBaselineProject) != .orderedSame {
            project = nextProject
        }
    }

    private func save() {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty, let entry = library.entry(id: entryID) else { return }
        if cleanedName != entry.displayName {
            guard library.rename(id: entryID, to: cleanedName) else { return }
        }
        let currentProject = entry.projectTag?.name ?? ""
        let nextProject = project.trimmingCharacters(in: .whitespacesAndNewlines)
        if nextProject.caseInsensitiveCompare(currentProject) != .orderedSame {
            let applied = nextProject.isEmpty
                ? library.setProject(id: entryID, name: nil)
                : library.setProject(id: entryID, name: nextProject)
            guard applied else { return }
        }
        onClose()
    }

}

private extension View {
    func fieldChrome() -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
        return frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(DesignTokens.Color.field, in: shape)
            .overlay {
                shape.strokeBorder(DesignTokens.Color.separator, lineWidth: 1)
            }
    }
}

extension View {
    func captureIdentityDrawer(isPresented: Binding<Bool>, entryID: UUID) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if isPresented.wrappedValue {
                CaptureIdentityDrawer(entryID: entryID) {
                    isPresented.wrappedValue = false
                }
                .transition(.move(edge: .bottom))
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.9), value: isPresented.wrappedValue)
    }
}
