import SwiftUI

/// What the service editor sheet is open for.
enum ServiceEditorTarget: Identifiable {
    case new(Workspace, ServiceDraft, source: String?)
    case edit(WorkspaceService)

    var id: String {
        switch self {
        case .new(let workspace, _, _): "new-\(workspace.persistentModelID.hashValue)"
        case .edit(let service): "edit-\(service.serviceID.uuidString)"
        }
    }
}

/// Add or edit one service: its name, the command that starts it, where that runs, the port
/// it should listen on and its environment.
struct ServiceEditorSheet: View {
    let target: ServiceEditorTarget
    let store: WorkspaceStore

    @Environment(\.dismiss) private var dismiss

    @State private var draft: ServiceDraft
    @State private var isChoosingDirectory = false
    @State private var saveError: String?

    init(target: ServiceEditorTarget, store: WorkspaceStore) {
        self.target = target
        self.store = store
        switch target {
        case .new(_, let draft, _): _draft = State(initialValue: draft)
        case .edit(let service): _draft = State(initialValue: ServiceDraft(editing: service))
        }
    }

    private var workspace: Workspace? {
        switch target {
        case .new(let workspace, _, _): workspace
        case .edit(let service): service.workspace
        }
    }

    private var editedService: WorkspaceService? {
        if case .edit(let service) = target { return service }
        return nil
    }

    /// Where the suggested values came from, for a new service that started from one.
    private var suggestionSource: String? {
        if case .new(_, _, let source) = target { return source }
        return nil
    }

    private var workspaceDirectory: String { workspace?.directoryPath ?? "" }

    /// Every service in the workspace except the one being edited.
    private var otherServices: [WorkspaceService] {
        (workspace?.orderedServices ?? []).filter { $0 !== editedService }
    }

    private func dependencyBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { draft.dependencyIDs.contains(id) },
            set: { isOn in
                draft.dependencyIDs.removeAll { $0 == id }
                if isOn { draft.dependencyIDs.append(id) }
            }
        )
    }

    private var problems: [ServiceDraft.Problem] {
        guard let workspace else { return [] }
        return draft.problems(
            workspaceDirectory: workspaceDirectory,
            siblings: WorkspaceStore.siblings(of: workspace, excluding: editedService)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if let suggestionSource {
                    Section {
                        Label("Filled in from \(suggestionSource). Check the command and port before saving.", systemImage: "wand.and.stars")
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(.secondary)
                    }
                }
                identitySection
                runSection
                dependencySection
                environmentSection
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            SheetFooter(
                errorMessage: saveError ?? (workspace == nil ? "This service no longer belongs to a workspace." : nil),
                quietNote: problems.first(where: \.isMissingField)?.message,
                primaryTitle: editedService == nil ? "Add Service" : "Save",
                isPrimaryEnabled: workspace != nil && problems.isEmpty,
                onCancel: { dismiss() },
                onPrimary: save
            )
        }
        .frame(width: 520, height: 600)
        .fileImporter(isPresented: $isChoosingDirectory, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): draft.workingDirectory = relativeToWorkspace(url.path)
            case .failure(let error): saveError = "The folder could not be chosen: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Sections

    private var identitySection: some View {
        Section("Service") {
            TextField("Name", text: $draft.name, prompt: Text("Frontend"))
            problemNote(matching: [.nameInUse])
        }
    }

    private var runSection: some View {
        Section {
            TextField("Command", text: $draft.command, prompt: Text("npm run dev"))
                .font(Theme.Typography.metric)
            problemNote(matching: [.multilineCommand])

            HStack(spacing: Theme.Spacing.small) {
                TextField("Working directory", text: $draft.workingDirectory, prompt: Text("Workspace folder"))
                    .font(Theme.Typography.metric)
                Button("Choose…") { isChoosingDirectory = true }
            }
            problemNote(matching: [.workingDirectoryNotFound, .workingDirectoryNotAFolder])

            TextField("Expected port", text: $draft.portText, prompt: Text("Optional"))
                .font(Theme.Typography.metric)
            problemNote(where: Self.isPortProblem)

            TextField("Health check URL", text: $draft.healthCheckText, prompt: Text("Optional, such as http://localhost:3000/health"))
                .font(Theme.Typography.metric)
            problemNote(matching: [.healthCheckNotAURL, .healthCheckNotLocal])
        } header: {
            Text("Run")
        } footer: {
            note("Runs in \((draft.resolvedWorkingDirectory(in: workspaceDirectory) as NSString).abbreviatingWithTildeInPath) through your login shell, exactly as if typed in Terminal. The port is how Overture tells the service is up. While it runs, Overture checks the health URL every few seconds, or connects to the port when there is no URL; any answer below 400 is healthy.")
        }
    }

    /// The other services in the workspace, each one a toggle: on means this service waits
    /// for it. A loop is caught here, before it can be saved.
    private var dependencySection: some View {
        Section {
            let others = otherServices
            if others.isEmpty {
                note("Nothing else in this workspace yet. Add another service to start them in order.")
            }

            ForEach(others) { other in
                Toggle(isOn: dependencyBinding(for: other.serviceID)) {
                    HStack(spacing: Theme.Spacing.small) {
                        Text(other.name)
                        if let port = other.expectedPort {
                            Text(":\(port)")
                                .font(Theme.Typography.metric)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            problemNote(where: Self.isDependencyProblem)
        } header: {
            Text("Starts After")
        } footer: {
            note("Overture starts these first and waits until each one's port is listening and its health URL answers, or until it has launched if it has neither. If one does not come up, this service is not started.")
        }
    }

    private var environmentSection: some View {
        Section {
            if draft.environment.isEmpty {
                note("No variables. The service gets your normal login environment.")
            }

            ForEach($draft.environment) { $entry in
                EnvironmentRow(entry: $entry) {
                    draft.environment.removeAll { $0.id == entry.id }
                }
            }

            problemNote(where: Self.isEnvironmentProblem)

            Button {
                draft.environment.append(EnvironmentEntry())
            } label: {
                Label("Add Variable", systemImage: "plus")
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Environment")
        } footer: {
            note("Locked values are secrets. They are stored in your Keychain, never in Overture's database, and are not shown again once saved.")
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private func problemNote(matching kinds: [ServiceDraft.Problem]) -> some View {
        problemNote(where: { kinds.contains($0) })
    }

    @ViewBuilder
    private func problemNote(where matches: (ServiceDraft.Problem) -> Bool) -> some View {
        if let problem = problems.first(where: matches) {
            Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(Color(tone: .orange))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.rowSubtitle)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func isPortProblem(_ problem: ServiceDraft.Problem) -> Bool {
        switch problem {
        case .portNotANumber, .portOutOfRange, .portNeedsRoot, .portInUse: true
        default: false
        }
    }

    private static func isDependencyProblem(_ problem: ServiceDraft.Problem) -> Bool {
        if case .dependencyCycle = problem { true } else { false }
    }

    private static func isEnvironmentProblem(_ problem: ServiceDraft.Problem) -> Bool {
        switch problem {
        case .missingKey, .invalidKey, .duplicateKey, .secretNeedsValue: true
        default: false
        }
    }

    /// A folder inside the workspace is stored relative to it, so moving the whole project
    /// keeps the service working.
    private func relativeToWorkspace(_ path: String) -> String {
        let root = workspaceDirectory
        if path == root { return "" }
        if !root.isEmpty, path.hasPrefix(root + "/") { return String(path.dropFirst(root.count + 1)) }
        return path
    }

    // MARK: Actions

    private func save() {
        do {
            switch target {
            case .new(let workspace, _, _): try store.addService(to: workspace, from: draft)
            case .edit(let service): try store.updateService(service, from: draft)
            }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

/// One variable: name, value, whether it is a secret, and remove.
private struct EnvironmentRow: View {
    @Binding var entry: EnvironmentEntry
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            TextField("Name", text: $entry.key, prompt: Text("NAME"))
                .labelsHidden()
                .font(Theme.Typography.metric)
                .frame(width: 150)
                .disabled(entry.keepsSavedSecret)

            valueField

            Button {
                entry.isSecret.toggle()
            } label: {
                Image(systemName: entry.isSecret ? "lock.fill" : "lock.open")
                    .foregroundStyle(entry.isSecret ? Color(tone: .orange) : .secondary)
                    .frame(width: 18)
            }
            .buttonStyle(.borderless)
            .disabled(entry.keepsSavedSecret)
            .help(entry.isSecret ? "Secret: stored in the Keychain" : "Plain: stored with the workspace. Click to make it a secret.")

            Button(action: onRemove) {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Remove this variable")
        }
    }

    @ViewBuilder
    private var valueField: some View {
        if entry.keepsSavedSecret {
            HStack(spacing: Theme.Spacing.small) {
                Text("Saved in Keychain")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Replace") {
                    entry.keepsSavedSecret = false
                    entry.value = ""
                }
                .controlSize(.small)
                .help("Type a new value. The saved one is kept until you save.")
            }
        } else if entry.isSecret {
            SecureField("Value", text: $entry.value, prompt: Text("value"))
                .labelsHidden()
        } else {
            TextField("Value", text: $entry.value, prompt: Text("value"))
                .labelsHidden()
                .font(Theme.Typography.metric)
        }
    }
}
