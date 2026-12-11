import SwiftData
import SwiftUI

struct WorkspacesView: View {
    let environment: AppEnvironment
    let chrome: SectionChrome

    @Query(sort: \Workspace.createdAt) private var workspaces: [Workspace]

    @State private var editor: WorkspaceEditorTarget?
    @State private var serviceEditor: ServiceEditorTarget?
    @State private var pendingDeletion: Workspace?
    @State private var pendingServiceDeletion: WorkspaceService?
    @State private var errorMessage: String?

    /// Folders of the workspaces left open, one per line. Keyed by folder because one folder
    /// belongs to one workspace and it survives a relaunch; a workspace pointed at a new folder
    /// simply starts folded again.
    @AppStorage("workspaces.expandedFolders") private var expandedFoldersStorage = ""

    /// Running projects not yet in a workspace. Offered first, so the usual way to make one
    /// is a single click on something the user already runs rather than a blank form.
    private var suggestions: [ProjectLocation] {
        WorkspaceStore.suggestions(
            from: environment.coordinator.visibleServices,
            existingFolders: workspaces.map(\.directoryPath)
        )
    }

    /// Recomputed from each scan, so the numbers move at the same pace as the Overview's.
    private var usage: [UUID: ResourceUsage] {
        ResourceUsage.perService(
            groups: environment.runner.processGroups,
            processes: environment.coordinator.snapshot.processes
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
        }
        // The popover's + button lands here.
        .onChange(of: environment.requestsNewWorkspace, initial: true) { _, requested in
            guard requested else { return }
            environment.requestsNewWorkspace = false
            openNewWorkspace(folder: "")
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
            Button(environment.runner.isActive(service) ? "Stop and Remove" : "Remove Service", role: .destructive) {
                deleteService(service)
            }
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
            Button(runningCount(in: workspace) > 0 ? "Stop and Delete" : "Delete Workspace", role: .destructive) {
                delete(workspace)
            }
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

    /// The count stands in for the section's description, since it says more.
    private var header: some View {
        SectionHeader(section: .workspaces, subtitle: countSummary, chrome: chrome) {
            Button {
                openNewWorkspace(folder: "")
            } label: {
                Label("New Workspace", systemImage: "plus")
            }
            .controlSize(.small)
            .keyboardShortcut("n", modifiers: .command)
            .help("Add a project as a workspace")
        }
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

                    let usage = self.usage
                    ForEach(workspaces) { workspace in
                        WorkspaceCard(
                            workspace: workspace,
                            runner: environment.runner,
                            lifecycle: environment.lifecycle,
                            health: environment.health,
                            usage: usage,
                            isExpanded: expandedFolders.contains(workspace.directoryPath),
                            onToggle: { toggleExpanded(workspace) },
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
            "CPU and memory count each running service and every process it started. Health is checked every few seconds: the health URL when a service has one, otherwise its port. Service output is not captured yet.",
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
        let running = runningCount(in: workspace)
        let stopPart = running == 0 ? "" : " The \(running == 1 ? "service" : "\(running) services") running now will be stopped first."
        return "This removes the workspace\(servicePart) from Overture.\(stopPart) The project folder and its files are not touched."
    }

    private func runningCount(in workspace: Workspace) -> Int {
        workspace.services.filter(environment.runner.isActive).count
    }

    private var expandedFolders: Set<String> {
        Set(expandedFoldersStorage.split(separator: "\n").map(String.init))
    }

    // MARK: Actions

    /// Also drops folders no workspace uses any more, so deleted workspaces don't pile up.
    private func toggleExpanded(_ workspace: Workspace) {
        var open = expandedFolders.intersection(workspaces.map(\.directoryPath))
        if open.remove(workspace.directoryPath) == nil {
            open.insert(workspace.directoryPath)
        }
        withAnimation(Theme.Motion.standard) {
            expandedFoldersStorage = open.sorted().joined(separator: "\n")
        }
    }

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

    /// A running service is stopped before it is removed, so Overture never loses track of a
    /// process it started. Force quitting is allowed here: the user asked for it to go.
    private func deleteService(_ service: WorkspaceService) {
        Task {
            let runner = environment.runner
            await runner.stop(service.serviceID, escalate: true)
            guard !runner.isActive(service) else {
                errorMessage = "\(service.name) could not be stopped, so it was not removed."
                return
            }
            let id = service.serviceID
            do {
                try environment.workspaces.deleteService(service)
                runner.forget(id)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func delete(_ workspace: Workspace) {
        Task {
            let runner = environment.runner
            let services = workspace.services
            for service in services where runner.isActive(service) {
                await runner.stop(service.serviceID, escalate: true)
            }
            if let stuck = services.first(where: runner.isActive) {
                errorMessage = "\(stuck.name) could not be stopped, so the \(workspace.name) workspace was not deleted."
                return
            }
            let ids = services.map(\.serviceID)
            do {
                try environment.workspaces.delete(workspace)
                ids.forEach(runner.forget)
            } catch {
                errorMessage = error.localizedDescription
            }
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
