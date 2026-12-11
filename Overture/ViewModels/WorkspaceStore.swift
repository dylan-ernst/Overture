import Foundation
import SwiftData

/// The only code that writes workspaces and their services. Views read through `@Query` on
/// the same context, so a change made here shows everywhere without being passed around.
///
/// Secret environment values go to `SecretStoring`, never to the database. The Keychain and
/// the database cannot share a transaction, so secrets are written first with an undo, and
/// the undo runs if the database save fails. Secrets a save made unnecessary are removed only
/// after the save succeeds.
@MainActor
final class WorkspaceStore {
    enum StoreError: LocalizedError, Equatable {
        case invalid([WorkspaceDraft.Problem])
        case invalidService([ServiceDraft.Problem])
        case saveFailed(String)
        case secretFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalid(let problems):
                problems.map(\.message).joined(separator: " ")
            case .invalidService(let problems):
                problems.map(\.message).joined(separator: " ")
            case .secretFailed(let reason):
                "A secret could not be stored in the Keychain, so nothing was saved: \(reason)"
            case .saveFailed(let reason):
                "The change could not be saved: \(reason)"
            }
        }
    }

    private let context: ModelContext
    private let secrets: SecretStoring
    private let activity: ActivityLog

    init(context: ModelContext, secrets: SecretStoring, activity: ActivityLog) {
        self.context = context
        self.secrets = secrets
        self.activity = activity
    }

    /// Oldest first, which is the order they were added and the order the screen keeps.
    /// Sorted here rather than by a fetch `SortDescriptor`, whose key path is not `Sendable`
    /// under strict concurrency. A person has tens of workspaces, not thousands.
    func workspaces() throws -> [Workspace] {
        try context.fetch(FetchDescriptor<Workspace>()).sorted { $0.createdAt < $1.createdAt }
    }

    /// Folder to name for every workspace except `excluded`, for the one-folder-one-workspace rule.
    func otherFolders(excluding excluded: Workspace?) throws -> [String: String] {
        var folders: [String: String] = [:]
        for workspace in try workspaces() where workspace !== excluded {
            folders[WorkspaceDraft.normalize(workspace.directoryPath)] = workspace.name
        }
        return folders
    }

    /// The color a new workspace should start with.
    func nextTone() throws -> AccentTone {
        WorkspaceAppearance.nextTone(after: try workspaces().map(\.tone))
    }

    @discardableResult
    func create(from draft: WorkspaceDraft) throws -> Workspace {
        try validate(draft, editing: nil)

        let workspace = Workspace(
            name: draft.trimmedName,
            directoryPath: WorkspaceDraft.normalize(draft.directoryPath),
            symbolName: draft.symbolName,
            prefersSymbol: draft.prefersSymbol,
            tone: draft.tone
        )
        context.insert(workspace)
        try save()
        activity.record(.success, "Created the \(workspace.name) workspace.", about: .workspace)
        return workspace
    }

    func update(_ workspace: Workspace, from draft: WorkspaceDraft) throws {
        try validate(draft, editing: workspace)

        workspace.name = draft.trimmedName
        workspace.directoryPath = WorkspaceDraft.normalize(draft.directoryPath)
        workspace.symbolName = draft.symbolName
        workspace.prefersSymbol = draft.prefersSymbol
        workspace.tone = draft.tone
        try save()
        activity.record(.info, "Updated the \(workspace.name) workspace.", about: .workspace)
    }

    /// Removes the workspace and its services. Never touches the project folder or anything
    /// running.
    ///
    /// The services are deleted by hand. The `.cascade` rule alone, measured on macOS 14 by
    /// reopening the store, only nullified the link and left every service in the database
    /// with `workspace == nil`.
    func delete(_ workspace: Workspace) throws {
        let name = workspace.name
        let serviceIDs = workspace.services.map(\.serviceID)
        for service in workspace.services {
            context.delete(service)
        }
        context.delete(workspace)
        try save()
        removeSecrets(of: serviceIDs, describedAs: "the \(name) workspace")
        activity.record(.info, "Deleted the \(name) workspace. The project folder was not touched.", about: .workspace)
    }

    // MARK: Services

    @discardableResult
    func addService(to workspace: Workspace, from draft: ServiceDraft) throws -> WorkspaceService {
        try validate(draft, in: workspace, editing: nil)

        let service = WorkspaceService(name: draft.trimmedName, command: draft.trimmedCommand)
        // New services go last. Dependencies, not this number, decide what waits for what;
        // it only breaks ties between services that could start together.
        service.startupOrder = (workspace.services.map(\.startupOrder).max() ?? -1) + 1
        apply(draft, to: service, siblings: Self.siblings(of: workspace, excluding: nil))

        let undoSecrets = try writeSecrets(of: draft, service: service.serviceID)
        context.insert(service)
        service.workspace = workspace
        do {
            try save()
        } catch {
            undoSecrets()
            throw error
        }

        activity.record(.success, "Added \(service.name) to \(workspace.name).", about: .workspace)
        return service
    }

    func updateService(_ service: WorkspaceService, from draft: ServiceDraft) throws {
        guard let workspace = service.workspace else {
            throw StoreError.saveFailed("\(service.name) no longer belongs to a workspace.")
        }
        try validate(draft, in: workspace, editing: service)

        let previousSecretKeys = Set(service.secretEnvironmentKeys)
        let undoSecrets = try writeSecrets(of: draft, service: service.serviceID)
        service.name = draft.trimmedName
        service.command = draft.trimmedCommand
        apply(draft, to: service, siblings: Self.siblings(of: workspace, excluding: service))
        do {
            try save()
        } catch {
            undoSecrets()
            throw error
        }

        let dropped = previousSecretKeys.subtracting(service.secretEnvironmentKeys)
        for key in dropped.sorted() {
            do {
                try secrets.removeValue(for: key, service: service.serviceID)
            } catch {
                activity.record(.warning, "\(key) for \(service.name) is no longer used but could not be removed from the Keychain: \(error.localizedDescription)", about: .workspace)
            }
        }
        activity.record(.info, "Updated \(service.name) in \(workspace.name).", about: .workspace)
    }

    func deleteService(_ service: WorkspaceService) throws {
        let name = service.name
        let id = service.serviceID
        let workspace = service.workspace

        // Nothing may keep depending on a service that is gone.
        for sibling in workspace?.services ?? [] where sibling !== service {
            sibling.dependencyIDs.removeAll { $0 == id }
        }
        context.delete(service)
        try save()
        removeSecrets(of: [id], describedAs: name)

        let place = workspace.map { " from \($0.name)" } ?? ""
        activity.record(.info, "Removed \(name)\(place).", about: .workspace)
    }

    /// The other services in a workspace, for the rules about names and ports that must not
    /// repeat and dependencies that must not loop.
    static func siblings(of workspace: Workspace, excluding excluded: WorkspaceService?) -> [ServiceDraft.Sibling] {
        workspace.orderedServices
            .filter { $0 !== excluded }
            .map {
                ServiceDraft.Sibling(name: $0.name, port: $0.expectedPort, id: $0.serviceID, dependencyIDs: $0.dependencyIDs)
            }
    }

    /// Projects with something running right now that no workspace covers yet, so the
    /// Workspaces screen can offer them instead of starting from a blank form.
    static func suggestions(from services: [DevService], existingFolders: some Sequence<String>) -> [ProjectLocation] {
        let taken = Set(existingFolders.map(WorkspaceDraft.normalize))
        var seen = Set<String>()
        var projects: [ProjectLocation] = []

        for service in services {
            guard let project = service.project else { continue }
            let root = WorkspaceDraft.normalize(project.root)
            guard !taken.contains(root), seen.insert(root).inserted else { continue }
            projects.append(project)
        }

        return projects.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    // MARK: Private

    private func validate(_ draft: ServiceDraft, in workspace: Workspace, editing service: WorkspaceService?) throws {
        let problems = draft.problems(
            workspaceDirectory: workspace.directoryPath,
            siblings: Self.siblings(of: workspace, excluding: service)
        )
        guard problems.isEmpty else { throw StoreError.invalidService(problems) }
    }

    /// Everything except the name and command, which the callers set themselves.
    private func apply(_ draft: ServiceDraft, to service: WorkspaceService, siblings: [ServiceDraft.Sibling]) {
        service.workingDirectory = draft.trimmedWorkingDirectory
        service.expectedPort = draft.expectedPort
        service.healthCheckURL = draft.healthCheckURL
        service.dependencyIDs = draft.savedDependencyIDs(siblings: siblings)

        let environment = draft.savedEnvironment
        service.environmentValues = Dictionary(
            environment.filter { !$0.isSecret }.map { ($0.key, $0.value) },
            uniquingKeysWith: { _, last in last }
        )
        service.secretEnvironmentKeys = environment.filter(\.isSecret).map(\.key)
    }

    /// Writes every secret the draft set a new value for, and returns how to put the Keychain
    /// back the way it was. A write that fails part way undoes the ones before it.
    private func writeSecrets(of draft: ServiceDraft, service: UUID) throws -> () -> Void {
        let changed = draft.savedEnvironment.filter { $0.isSecret && !$0.keepsSavedSecret }
        var restores: [(key: String, previous: String?)] = []

        let undo = { [secrets] in
            for restore in restores.reversed() {
                if let previous = restore.previous {
                    try? secrets.setValue(previous, for: restore.key, service: service)
                } else {
                    try? secrets.removeValue(for: restore.key, service: service)
                }
            }
        }

        do {
            for entry in changed {
                let previous = try secrets.value(for: entry.key, service: service)
                try secrets.setValue(entry.value, for: entry.key, service: service)
                restores.append((entry.key, previous))
            }
        } catch {
            undo()
            activity.record(.failure, "A secret could not be stored in the Keychain: \(error.localizedDescription)", about: .workspace)
            throw StoreError.secretFailed(error.localizedDescription)
        }

        return undo
    }

    /// Runs after the database no longer refers to these services, so a failure here leaves
    /// an unused Keychain item, never a service with a missing secret. It says so either way.
    private func removeSecrets(of serviceIDs: [UUID], describedAs description: String) {
        for id in serviceIDs {
            do {
                try secrets.removeAll(service: id)
            } catch {
                activity.record(.warning, "Secrets for \(description) could not be removed from the Keychain. They are labelled \"Overture:\" in Keychain Access. \(error.localizedDescription)", about: .workspace)
            }
        }
    }

    private func validate(_ draft: WorkspaceDraft, editing workspace: Workspace?) throws {
        let problems = draft.problems(otherFolders: try otherFolders(excluding: workspace))
        guard problems.isEmpty else { throw StoreError.invalid(problems) }
    }

    /// A failed save is put back, so the screen never shows a change that is not on disk.
    private func save() throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            activity.record(.failure, "A workspace change could not be saved: \(error.localizedDescription)", about: .workspace)
            throw StoreError.saveFailed(error.localizedDescription)
        }
    }
}
