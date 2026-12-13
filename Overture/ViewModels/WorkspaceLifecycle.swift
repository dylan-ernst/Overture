import Foundation
import Observation
import SwiftData

/// Starts, stops and restarts services in dependency order, on top of `ServiceRunner`,
/// which still owns every process.
///
/// A service starts once everything it waits for is ready, so services that do not depend on
/// each other start together. Ready means the expected port is listening and, when the service
/// has a health check URL, that URL answers; a service with neither is ready once it has launched. When a service fails to come up, everything
/// that needs it is skipped with the reason, and what is already running is left alone.
@MainActor
@Observable
final class WorkspaceLifecycle {
    private enum Outcome {
        case ready
        /// Names the service that actually failed, so a skip deep in a chain can say why.
        case failed(root: String)
    }

    /// Workspaces with a start, stop or restart in progress, so the card can show it and a
    /// second click cannot interleave with the first.
    private(set) var busyWorkspaces: Set<PersistentIdentifier> = []

    private let runner: ServiceRunner
    private let activity: ActivityLog
    /// Whether anything is listening on a TCP port right now, read fresh rather than from the
    /// last scan, which can be seconds old.
    private let isListening: @MainActor (Int) async -> Bool
    /// Whether a health check passes. Nil skips URL checks, so readiness is the port alone.
    private let isHealthy: (@MainActor (HealthCheck) async -> Bool)?
    private let readyTimeout: Duration
    private let pollInterval: Duration

    init(
        runner: ServiceRunner,
        activity: ActivityLog,
        isListening: @escaping @MainActor (Int) async -> Bool,
        isHealthy: (@MainActor (HealthCheck) async -> Bool)? = nil,
        readyTimeout: Duration = .seconds(60),
        pollInterval: Duration = .milliseconds(500)
    ) {
        self.runner = runner
        self.activity = activity
        self.isListening = isListening
        self.isHealthy = isHealthy
        self.readyTimeout = readyTimeout
        self.pollInterval = pollInterval
    }

    func isBusy(_ workspace: Workspace) -> Bool {
        busyWorkspaces.contains(workspace.persistentModelID)
    }

    func startWorkspace(_ workspace: Workspace) async {
        await exclusively(workspace) {
            await self.start(in: workspace, targets: nil)
        }
    }

    func stopWorkspace(_ workspace: Workspace) async {
        await exclusively(workspace) {
            await self.stopAll(in: workspace)
        }
    }

    func restartWorkspace(_ workspace: Workspace) async {
        await exclusively(workspace) {
            await self.stopAll(in: workspace)
            await self.start(in: workspace, targets: nil)
        }
    }

    /// Starts one service, first starting whatever it waits for that is not up yet.
    func start(_ service: WorkspaceService) async {
        guard let workspace = service.workspace else {
            // The runner says why it cannot start a service with no workspace.
            runner.start(service)
            return
        }
        await start(in: workspace, targets: [service.serviceID])
    }

    /// Stops one service and starts it again. Services that need it are left running.
    func restart(_ service: WorkspaceService) async {
        await runner.stop(service.serviceID)
        // The runner has already said why it could not stop it.
        guard !runner.isActive(service) else { return }
        await start(service)
    }

    // MARK: Private

    /// `targets` nil starts the whole workspace. Otherwise only the targets and what they need.
    private func start(in workspace: Workspace, targets: Set<UUID>?) async {
        let graph = ServiceGraph(workspace: workspace)
        let order: [UUID]
        do {
            order = try graph.startOrder(for: targets)
        } catch {
            activity.record(.failure, "\(workspace.name) could not start. \(error.localizedDescription) Edit one of them to break the loop.", about: .workspace)
            return
        }

        let services = Dictionary(uniqueKeysWithValues: workspace.services.map { ($0.serviceID, $0) })
        var outcomes: [UUID: Task<Outcome, Never>] = [:]

        // In start order, so every dependency's task exists before the tasks that await it.
        for id in order {
            guard let service = services[id] else { continue }
            let dependencies = graph.dependencies(of: id).compactMap { dependency in
                outcomes[dependency].map { (id: dependency, outcome: $0) }
            }
            if !dependencies.isEmpty {
                runner.markWaiting(service, on: dependencies.map { graph.name(of: $0.id) }.formatted(.list(type: .and)))
            }
            let strict = targets?.contains(id) ?? false
            outcomes[id] = Task {
                await self.bringUp(service, after: dependencies, graph: graph, strict: strict)
            }
        }

        var failed = 0
        for task in outcomes.values {
            if case .failed = await task.value { failed += 1 }
        }
        if targets == nil {
            if failed == 0 {
                activity.record(.success, "Started the \(workspace.name) workspace.", about: .workspace, alert: .workspaceStarted)
            } else {
                activity.record(.warning, "\(order.count - failed) of \(order.count) services in \(workspace.name) are up. The messages above say why the rest are not.", about: .workspace)
            }
        }
    }

    /// `strict` is for the service the user clicked: it always goes through the runner, so a
    /// port someone else holds is reported as a problem. A dependency or a whole-workspace
    /// start instead counts a port that is already listening as that service being up, which
    /// is what lets a Homebrew database already running satisfy the app that needs it.
    private func bringUp(
        _ service: WorkspaceService,
        after dependencies: [(id: UUID, outcome: Task<Outcome, Never>)],
        graph: ServiceGraph,
        strict: Bool
    ) async -> Outcome {
        if runner.isActive(service) { return await waitUntilReady(service, launched: true) }

        for dependency in dependencies {
            if case .failed(let root) = await dependency.outcome.value {
                let needed = graph.name(of: dependency.id)
                let reason = root == needed
                    ? "\(root) did not start."
                    : "\(root) did not start, and \(needed) needs it."
                runner.markSkipped(service, because: reason)
                return .failed(root: root)
            }
        }

        if !strict, !runner.isActive(service), let port = service.expectedPort, await isListening(port) {
            runner.clearPending(service)
            // Whatever holds the port still has to answer the health URL, when there is one.
            let outcome = await waitUntilReady(service, launched: false)
            if case .ready = outcome {
                activity.record(.info, "\(ServiceRunner.label(for: service)) was not started: port \(port) is already listening, so it counts as up.", about: ServiceRunner.subject(for: service))
            }
            return outcome
        }

        runner.start(service)
        // The runner has recorded why it could not start.
        guard runner.isActive(service) else { return .failed(root: service.name) }
        return await waitUntilReady(service, launched: true)
    }

    /// Bounded: a fixed number of checks, so a service that never opens its port or never
    /// answers its health check cannot hold the rest of the workspace forever. `launched` is
    /// false for a port something else already holds, which Overture cannot watch exit.
    private func waitUntilReady(_ service: WorkspaceService, launched: Bool) async -> Outcome {
        let port = service.expectedPort
        let url = healthURL(of: service)
        guard port != nil || url != nil else { return .ready }

        let attempts = max(1, Int(readyTimeout / pollInterval))
        var missing: String?
        for attempt in 0...attempts {
            missing = await unmetReadiness(port: port, url: url)
            if missing == nil { return .ready }
            guard attempt < attempts else { break }
            // It ended on its own; the runner has recorded how and its last output.
            guard !launched || runner.isActive(service) else { return .failed(root: service.name) }
            try? await Task.sleep(for: pollInterval)
        }

        let seconds = Int(readyTimeout.components.seconds)
        let rest = launched ? "It is still running; anything that needs it was not started." : "Anything that needs it was not started."
        activity.record(.failure, "\(ServiceRunner.label(for: service)) did not \(missing ?? "come up") within \(seconds) seconds. \(rest)", about: ServiceRunner.subject(for: service))
        return .failed(root: service.name)
    }

    /// What is still missing, worded to follow "did not", or nil once the service is ready.
    /// The port is checked first, since a URL cannot answer before its server is listening.
    private func unmetReadiness(port: Int?, url: URL?) async -> String? {
        if let port, !(await isListening(port)) { return "open port \(port)" }
        if let url, let isHealthy, !(await isHealthy(.http(url))) { return "answer its health check at \(url.absoluteString)" }
        return nil
    }

    private func healthURL(of service: WorkspaceService) -> URL? {
        guard let text = service.healthCheckURL, case .success(let url) = HealthCheck.parseURL(text) else { return nil }
        return url
    }

    /// Everything that waits for a service stops before it, so an app never loses its
    /// database while it is still running.
    private func stopAll(in workspace: Workspace) async {
        let graph = ServiceGraph(workspace: workspace)
        var stops: [UUID: Task<Void, Never>] = [:]

        for id in graph.stopOrder() {
            let dependents = graph.dependents(of: id).compactMap { stops[$0] }
            stops[id] = Task {
                for dependent in dependents { await dependent.value }
                // A dependent that would not stop does not keep this one running: the user
                // asked for the whole workspace to stop, and the runner reports what stuck.
                await self.runner.stop(id)
            }
        }
        for stop in stops.values { await stop.value }
    }

    private func exclusively(_ workspace: Workspace, _ work: @MainActor () async -> Void) async {
        let key = workspace.persistentModelID
        // The card disables its controls while busy, so this only stops a double click.
        guard busyWorkspaces.insert(key).inserted else { return }
        defer { busyWorkspaces.remove(key) }
        await work()
    }
}
