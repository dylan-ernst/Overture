import SwiftData
import SwiftUI

struct WorkspacesView: View {
    let environment: AppEnvironment

    @Query(sort: \Workspace.createdAt) private var workspaces: [Workspace]

    @State private var editor: WorkspaceEditorTarget?
    @State private var serviceEditor: ServiceEditorTarget?
    @State private var pendingDeletion: Workspace?
    @State private var pendingServiceDeletion: WorkspaceService?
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
        .sheet(item: $serviceEditor) { target in
            ServiceEditorSheet(target: target, store: environment.workspaces)
        }
        .confirmationDialog(
            "Remove \(pendingServiceDeletion?.name ?? "") from the workspace?",
            isPresented: Binding(
                get: { pendingServiceDeletion != nil },
                set: { if !$0 { pendingServiceDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingServiceDeletion
        ) { service in
            Button("Remove Service", role: .destructive) { deleteService(service) }
            Button("Cancel", role: .cancel) {}
        } message: { service in
            Text(service.secretEnvironmentKeys.isEmpty
                ? "Its command and settings are removed from Overture."
                : "Its command, settings and Keychain secrets are removed from Overture.")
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

                    ForEach(workspaces) { workspace in
                        WorkspaceCard(
                            workspace: workspace,
                            onEdit: { editor = .edit(workspace) },
                            onDelete: { pendingDeletion = workspace },
                            onAddService: { openNewService(in: workspace) },
                            onEditService: { serviceEditor = .edit($0) },
                            onDeleteService: { pendingServiceDeletion = $0 }
                        )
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
            "Starting and stopping a workspace comes next. For now a workspace holds its services and what they need to run.",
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
        let servicePart = services == 0 ? "" : " and its \(services) \(services == 1 ? "service" : "services"), with any Keychain secrets,"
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

    /// A workspace's first service starts from what its folder says about how it runs, so
    /// adding Lift's dev server is a check and a click rather than typing.
    private func openNewService(in workspace: Workspace) {
        if workspace.services.isEmpty,
           let suggestion = ServiceSuggester().suggestion(forFolder: workspace.directoryPath) {
            serviceEditor = .new(workspace, ServiceDraft(suggestion: suggestion), source: suggestion.source)
        } else {
            serviceEditor = .new(workspace, ServiceDraft(), source: nil)
        }
    }

    private func deleteService(_ service: WorkspaceService) {
        do {
            try environment.workspaces.deleteService(service)
        } catch {
            errorMessage = error.localizedDescription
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
