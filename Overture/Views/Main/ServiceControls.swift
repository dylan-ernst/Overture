import Foundation

/// Decides how a row or card starts and stops its service, so the popover and the overview
/// make the same choice.
@MainActor
struct ServiceControls {
    let environment: AppEnvironment
    let workspaces: [Workspace]

    /// Nil unless this is a workspace service, the only kind with a command to run. Starts
    /// whatever it depends on first.
    func startAction(for workspaceServiceID: UUID?) -> (() -> Void)? {
        guard let service = workspaceServiceID.flatMap(workspaceService) else { return nil }
        let lifecycle = environment.lifecycle
        return { Task { await lifecycle.start(service) } }
    }

    /// Overture stops what it started through the runner, which owns the whole process
    /// group. Anything else goes through the guarded single process stop.
    func stopAction(live: DevService?, workspaceServiceID: UUID?) -> (() -> Void)? {
        let runner = environment.runner
        if let managed = workspaceServiceID.flatMap(workspaceService), runner.isActive(managed) {
            let id = managed.serviceID
            return { Task { await runner.stop(id) } }
        }
        if let live {
            let actions = environment.actions
            return { Task { await actions.requestTermination(of: live) } }
        }
        return nil
    }

    private func workspaceService(_ id: UUID) -> WorkspaceService? {
        for workspace in workspaces {
            if let service = workspace.services.first(where: { $0.serviceID == id }) { return service }
        }
        return nil
    }
}
