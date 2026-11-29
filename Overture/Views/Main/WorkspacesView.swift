import SwiftData
import SwiftUI

struct WorkspacesView: View {
    let environment: AppEnvironment

    @Query(sort: \Workspace.createdAt) private var workspaces: [Workspace]

    @State private var editor: WorkspaceEditorTarget?
    @State private var pendingDeletion: Workspace?
    @State private var errorMessage: String?

    /// Running projects not yet in a workspace. Offered first, so the usual way to make one
    /// is a single click on something the user already runs rather than a blank form.
    private var suggestions: [ProjectLocation] {
        WorkspaceStore.suggestions(
            from: environment.coordinator.visibleServices,
            existingFolders: workspaces.map(\.directoryPath)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .sheet(item: $editor) { target in
            WorkspaceEditorSheet(target: target, store: environment.workspaces)
        }
        .confirmationDialog(
            "Delete the \(pendingDeletion?.name ?? "") workspace?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { workspace in
            Button("Delete Workspace", role: .destructive) { delete(workspace) }
            Button("Cancel", role: .cancel) {}
        } message: { workspace in
            Text(deletionMessage(for: workspace))
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            presenting: errorMessage
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: Theme.Spacing.medium) {
            Text(countSummary)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                openNewWorkspace(folder: "")
            } label: {
                Label("New Workspace", systemImage: "plus")
            }
            .controlSize(.small)
            .keyboardShortcut("n", modifiers: .command)
            .help("Add a project as a workspace")
        }
        .padding(Theme.Spacing.medium)
    }

    @ViewBuilder
    private var content: some View {
        if workspaces.isEmpty && suggestions.isEmpty {
            EmptyStateView(
                symbolName: "folder.badge.plus",
                title: "No workspaces yet",
                message: "A workspace is one project and the services it runs. Start with the project folder.",
                actionTitle: "New Workspace",
                action: { openNewWorkspace(folder: "") }
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.large) {
                    if !suggestions.isEmpty {
                        suggestionsCard
                    }

                    if !workspaces.isEmpty {
                        VStack(spacing: 2) {
                            ForEach(workspaces) { workspace in
                                WorkspaceRow(
                                    workspace: workspace,
                                    onEdit: { editor = .edit(workspace) },
                                    onDelete: { pendingDeletion = workspace }
                                )
                            }
                        }
                    }

                    phaseNote
                }
                .padding(Theme.Spacing.medium)
            }
        }
    }

    private var suggestionsCard: some View {
        Card(title: "Running now, not in a workspace", systemImage: "sparkles") {
            VStack(spacing: 2) {
                ForEach(suggestions, id: \.root) { project in
                    HStack(spacing: Theme.Spacing.medium) {
                        ServiceIconTile(symbolName: WorkspaceAppearance.defaultSymbol, tone: .gray)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(project.displayName)
                                .font(Theme.Typography.rowTitle)
                                .lineLimit(1)
                            Text(project.abbreviatedRoot)
                                .font(Theme.Typography.rowSubtitle)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: Theme.Spacing.small)

                        Button("Add") { openNewWorkspace(folder: project.root) }
                            .controlSize(.small)
                            .help("Make \(project.displayName) a workspace")
                    }
                    .padding(.vertical, Theme.Spacing.tight)
                }
            }
        }
    }

    /// Says what this screen cannot do yet, rather than leaving the user to look for it.
    private var phaseNote: some View {
        Label(
            "Adding services and starting a workspace come next. For now a workspace holds its folder, icon and color.",
            systemImage: "info.circle"
        )
        .font(Theme.Typography.rowSubtitle)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var countSummary: String {
        switch workspaces.count {
        case 0: "No workspaces"
        case 1: "1 workspace"
        default: "\(workspaces.count) workspaces"
        }
    }

    private func deletionMessage(for workspace: Workspace) -> String {
        let services = workspace.services.count
        let servicePart = services == 0 ? "" : " and its \(services) \(services == 1 ? "service" : "services")"
        return "This removes the workspace\(servicePart) from Overture. The project folder and its files are not touched."
    }

    // MARK: Actions

    private func openNewWorkspace(folder: String) {
        do {
            editor = .new(WorkspaceDraft(folder: folder, tone: try environment.workspaces.nextTone()))
        } catch {
            errorMessage = "Workspaces could not be read: \(error.localizedDescription)"
        }
    }

    private func delete(_ workspace: Workspace) {
        do {
            try environment.workspaces.delete(workspace)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// What the editor sheet is open for.
enum WorkspaceEditorTarget: Identifiable {
    case new(WorkspaceDraft)
    case edit(Workspace)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let workspace): "edit-\(workspace.persistentModelID.hashValue)"
        }
    }
}

private struct WorkspaceRow: View {
    let workspace: Workspace
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    /// Checked on every draw rather than stored, because the folder can be moved or deleted
    /// in Finder at any time. One `stat` per row is cheap.
    private var folderExists: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: workspace.directoryPath, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            ServiceIconTile(symbolName: workspace.symbolName, tone: workspace.tone, size: 32)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Theme.Spacing.small) {
                    Text(workspace.name)
                        .font(Theme.Typography.rowTitle)
                        .lineLimit(1)

                    if !folderExists {
                        TechnologyTag(name: "Folder not found", tone: .orange)
                            .help("Nothing is at \(abbreviatedPath) any more. Edit the workspace to choose where it moved.")
                    }
                }

                Text("\(abbreviatedPath)  ·  \(serviceSummary)")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Theme.Spacing.small)

            HStack(spacing: Theme.Spacing.tight) {
                RowIconButton(symbolName: "folder", help: "Open the project folder in Finder", action: openFolder)
                    .disabled(!folderExists)
                RowIconButton(symbolName: "pencil", help: "Edit workspace", action: onEdit)
                RowIconButton(symbolName: "trash", help: "Delete workspace", tone: .red, action: onDelete)
            }
            .opacity(isHovering ? 1 : 0)
            .animation(Theme.Motion.standard, value: isHovering)
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, Theme.Spacing.small)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.06 : 0))
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
        .onTapGesture(count: 2, perform: onEdit)
        .contextMenu {
            Button("Edit Workspace", action: onEdit)
            Button("Open Project Folder", action: openFolder)
                .disabled(!folderExists)
            Button("Copy Project Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(workspace.directoryPath, forType: .string)
            }
            Divider()
            Button("Delete Workspace", role: .destructive, action: onDelete)
        }
    }

    private var abbreviatedPath: String {
        (workspace.directoryPath as NSString).abbreviatingWithTildeInPath
    }

    private var serviceSummary: String {
        switch workspace.services.count {
        case 0: "No services yet"
        case 1: "1 service"
        default: "\(workspace.services.count) services"
        }
    }

    private func openFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: workspace.directoryPath)])
    }
}
