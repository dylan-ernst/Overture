import Foundation
import SwiftData

/// The only code that writes workspaces. Views read through `@Query` on the same context,
/// so a change made here shows everywhere without being passed around.
@MainActor
final class WorkspaceStore {
    enum StoreError: LocalizedError, Equatable {
        case invalid([WorkspaceDraft.Problem])
        case saveFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalid(let problems):
                problems.map(\.message).joined(separator: " ")
            case .saveFailed(let reason):
                "The change could not be saved: \(reason)"
            }
        }
    }

    private let context: ModelContext
    private let activity: ActivityLog

    init(context: ModelContext, activity: ActivityLog) {
        self.context = context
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
            tone: draft.tone
        )
        context.insert(workspace)
        try save()
        activity.record(.success, "Created the \(workspace.name) workspace.")
        return workspace
    }

    func update(_ workspace: Workspace, from draft: WorkspaceDraft) throws {
        try validate(draft, editing: workspace)

        workspace.name = draft.trimmedName
        workspace.directoryPath = WorkspaceDraft.normalize(draft.directoryPath)
        workspace.symbolName = draft.symbolName
        workspace.tone = draft.tone
        try save()
        activity.record(.info, "Updated the \(workspace.name) workspace.")
    }

    /// Removes the workspace and its services. Never touches the project folder or anything
    /// running.
    ///
    /// The services are deleted by hand. The `.cascade` rule alone, measured on macOS 14 by
    /// reopening the store, only nullified the link and left every service in the database
    /// with `workspace == nil`.
    func delete(_ workspace: Workspace) throws {
        let name = workspace.name
        for service in workspace.services {
            context.delete(service)
        }
        context.delete(workspace)
        try save()
        activity.record(.info, "Deleted the \(name) workspace. The project folder was not touched.")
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
            activity.record(.failure, "A workspace change could not be saved: \(error.localizedDescription)")
            throw StoreError.saveFailed(error.localizedDescription)
        }
    }
}
