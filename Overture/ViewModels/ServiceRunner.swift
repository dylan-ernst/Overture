import Darwin
import Foundation
import Observation

/// Starts and stops workspace services, and is the one record of what Overture owns.
///
/// Only a process group this runner launched is ever signalled, and only while it is still
/// tracked here, so stopping a service can never reach a process Overture did not start.
@MainActor
@Observable
final class ServiceRunner {
    enum State: Equatable {
        case running(pid: Int32, startedAt: Date)
        case stopping(pid: Int32, startedAt: Date)
        /// Ended because the user stopped it.
        case stopped(at: Date)
        /// Ended on its own, with the last thing it printed.
        case exited(ServiceExit, at: Date, lastOutput: String)
        case failedToStart(String)
        /// Not launched yet: part of a start that is waiting for these services to be ready.
        case waiting(on: String)
        /// Not launched, because something it depends on did not come up.
        case skipped(String)

        /// Something Overture started is still running.
        var isActive: Bool {
            switch self {
            case .running, .stopping: true
            case .stopped, .exited, .failedToStart, .waiting, .skipped: false
            }
        }
    }

    enum StartProblem: LocalizedError, Equatable {
        case noWorkspace
        case folderNotFound(String)
        case portInUse(Int, by: String)
        case secretMissing(String)
        case secretUnreadable(String, reason: String)

        var errorDescription: String? {
            switch self {
            case .noWorkspace:
                "It no longer belongs to a workspace."
            case .folderNotFound(let path):
                "\((path as NSString).abbreviatingWithTildeInPath) does not exist."
            case .portInUse(let port, let owner):
                "Port \(port) is already in use by \(owner). Stop that first."
            case .secretMissing(let key):
                "The secret \(key) is not in the Keychain. Edit the service and enter it again."
            case .secretUnreadable(let key, let reason):
                "The secret \(key) could not be read from the Keychain: \(reason)"
            }
        }
    }

    private(set) var states: [UUID: State] = [:]

    private var processes: [UUID: LaunchedProcess] = [:]
    private var labels: [UUID: String] = [:]
    /// Kept beside the label for the same reason: a service can be renamed or deleted while
    /// it runs, and its stop or exit should still be filed under the project it started in.
    private var subjects: [UUID: ActivitySubject] = [:]
    private var stopRequested: Set<UUID> = []

    private let launcher: ServiceLaunching
    private let secrets: SecretStoring
    private let settings: AppSettings
    private let activity: ActivityLog
    /// Who holds a port right now, from the latest scan, or nil when it is free.
    private let portOwner: @MainActor (Int) -> String?
    private let gracePeriod: Duration
    private let pollInterval: Duration

    init(
        launcher: ServiceLaunching,
        secrets: SecretStoring,
        settings: AppSettings,
        activity: ActivityLog,
        portOwner: @escaping @MainActor (Int) -> String?,
        gracePeriod: Duration = .seconds(3),
        pollInterval: Duration = .milliseconds(100)
    ) {
        self.launcher = launcher
        self.secrets = secrets
        self.settings = settings
        self.activity = activity
        self.portOwner = portOwner
        self.gracePeriod = gracePeriod
        self.pollInterval = pollInterval
    }

    func state(of service: WorkspaceService) -> State? {
        states[service.serviceID]
    }

    func isActive(_ service: WorkspaceService) -> Bool {
        states[service.serviceID]?.isActive ?? false
    }

    var activeCount: Int {
        states.values.filter(\.isActive).count
    }

    /// The process group of every service Overture is running, so what each one uses can be
    /// added up from the scan, its children included.
    var processGroups: [UUID: Int32] {
        processes.mapValues(\.processGroup)
    }

    /// Starts the service unless it is already running. The outcome, including why it could
    /// not start, lands in `states` and the activity list rather than being thrown, because
    /// the row that was clicked is where the user is looking.
    func start(_ service: WorkspaceService) {
        let id = service.serviceID
        guard !isActive(service) else { return }

        let label = Self.label(for: service)
        let subject = Self.subject(for: service)
        do {
            let process = try launcher.launch(try launchSpec(for: service))
            processes[id] = process
            labels[id] = label
            subjects[id] = subject
            states[id] = .running(pid: process.pid, startedAt: Date())
            activity.record(.success, "Started \(label), pid \(process.pid).", about: subject)
            watch(process, id: id)
        } catch {
            let message = error.localizedDescription
            states[id] = .failedToStart(message)
            activity.record(.failure, "\(label) could not start. \(message)", about: subject)
        }
    }

    /// SIGTERM to the whole group, then SIGKILL after the grace period when `escalate`
    /// allows it (the Settings preference by default). Returns once the group is gone or
    /// Overture has given up, so a caller like quit can rely on the result.
    func stop(_ serviceID: UUID, escalate: Bool? = nil) async {
        guard let process = processes[serviceID],
              case .running(let pid, let startedAt) = states[serviceID] else { return }
        let label = labels[serviceID] ?? "The service"
        let group = process.processGroup

        stopRequested.insert(serviceID)
        states[serviceID] = .stopping(pid: pid, startedAt: startedAt)

        do {
            try launcher.signal(group: group, SIGTERM)
            if await waitForGroupToEnd(group, within: gracePeriod) {
                await settle(serviceID, process)
                return
            }

            guard escalate ?? settings.forceQuitUnresponsive else {
                keepRunning(serviceID, pid: pid, startedAt: startedAt)
                activity.record(.warning, "\(label) did not stop and is still running. Turn on force quitting in Settings to stop it anyway.", about: subjects[serviceID] ?? .service(nil))
                return
            }

            try launcher.signal(group: group, SIGKILL)
            if await waitForGroupToEnd(group, within: .seconds(2)) {
                activity.record(.warning, "\(label) did not stop within \(gracePeriod.formattedSeconds), so it was force quit.", about: subjects[serviceID] ?? .service(nil))
                await settle(serviceID, process)
                return
            }
            keepRunning(serviceID, pid: pid, startedAt: startedAt)
            activity.record(.failure, "\(label) could not be stopped, even by force quitting.", about: subjects[serviceID] ?? .service(nil))
        } catch {
            keepRunning(serviceID, pid: pid, startedAt: startedAt)
            activity.record(.failure, "\(label) could not be stopped. \(error.localizedDescription)", about: subjects[serviceID] ?? .service(nil))
        }
    }

    /// Stops every service Overture is running, all at once.
    func stopAll(escalate: Bool? = nil) async {
        let ids = Array(processes.keys)
        await withTaskGroup(of: Void.self) { group in
            for id in ids {
                group.addTask { await self.stop(id, escalate: escalate) }
            }
        }
    }

    /// Shows that a dependency-ordered start is holding this service back. Ignored for a
    /// service that is already running, whose state is the truer thing to show.
    func markWaiting(_ service: WorkspaceService, on names: String) {
        guard !isActive(service) else { return }
        states[service.serviceID] = .waiting(on: names)
    }

    /// Drops a waiting mark for a service that turned out not to need launching.
    func clearPending(_ service: WorkspaceService) {
        if case .waiting = states[service.serviceID] { states[service.serviceID] = nil }
    }

    func markSkipped(_ service: WorkspaceService, because reason: String) {
        guard !isActive(service) else { return }
        states[service.serviceID] = .skipped(reason)
        activity.record(.warning, "\(Self.label(for: service)) was not started. \(reason)", about: Self.subject(for: service))
    }

    /// Drops what is remembered about a service that has been deleted. Only valid once it
    /// has stopped, since a running one must stay tracked.
    func forget(_ serviceID: UUID) {
        guard !(states[serviceID]?.isActive ?? false) else { return }
        states[serviceID] = nil
        labels[serviceID] = nil
        subjects[serviceID] = nil
    }

    // MARK: Private

    private func launchSpec(for service: WorkspaceService) throws -> LaunchSpec {
        guard let workspace = service.workspace else { throw StartProblem.noWorkspace }

        let directory = ServiceDraft.resolveWorkingDirectory(service.workingDirectory, in: workspace.directoryPath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw StartProblem.folderNotFound(directory)
        }

        // Starting into a taken port only ends in an "address in use" crash a moment later.
        if let port = service.expectedPort, let owner = portOwner(port) {
            throw StartProblem.portInUse(port, by: owner)
        }

        var environment = service.environmentValues
        for key in service.secretEnvironmentKeys {
            let value: String?
            do {
                value = try secrets.value(for: key, service: service.serviceID)
            } catch {
                throw StartProblem.secretUnreadable(key, reason: error.localizedDescription)
            }
            guard let value else { throw StartProblem.secretMissing(key) }
            environment[key] = value
        }

        return LaunchSpec(command: service.command, workingDirectory: directory, environment: environment)
    }

    /// Follows the service until nothing it started is left. The shell can exit while a
    /// process it put in the background lives on in the group, and that process is still
    /// Overture's to stop, so the service counts as running until the group is empty.
    private func watch(_ process: LaunchedProcess, id: UUID) {
        Task { [weak self, launcher] in
            let exit = await process.exitStatus()
            while launcher.isGroupAlive(process.processGroup) {
                try? await Task.sleep(for: .seconds(1))
            }
            self?.finish(id, process: process, exit: exit)
        }
    }

    private func finish(_ id: UUID, process: LaunchedProcess, exit: ServiceExit) {
        guard processes[id] === process else { return }
        processes[id] = nil
        let label = labels[id] ?? "A service"

        if stopRequested.remove(id) != nil {
            states[id] = .stopped(at: Date())
            activity.record(.info, "Stopped \(label).", about: subjects[id] ?? .service(nil))
            return
        }

        let lastOutput = process.outputTail()
        states[id] = .exited(exit, at: Date(), lastOutput: lastOutput)
        let lastLine = lastOutput.split(separator: "\n").last.map { " Last output: \($0)" } ?? ""
        switch exit {
        case .exited(code: 0):
            activity.record(.info, "\(label) finished.", about: subjects[id] ?? .service(nil))
        case .exited(let code):
            activity.record(.failure, "\(label) exited with code \(code).\(lastLine)", about: subjects[id] ?? .service(nil), alert: .serviceCrashed)
        case .signalled(let signal):
            activity.record(.failure, "\(label) was ended by signal \(signal).\(lastLine)", about: subjects[id] ?? .service(nil), alert: .serviceCrashed)
        }
    }

    /// Records the stop as soon as the group is gone, rather than leaving it to the watcher's
    /// next one-second check. Until then the service still read as active, so a restart
    /// right after a stop skipped starting it again. The group leader is already dead, so
    /// its exit status is ready; the watcher's own `finish` then finds nothing to do.
    private func settle(_ id: UUID, _ process: LaunchedProcess) async {
        let exit = await process.exitStatus()
        finish(id, process: process, exit: exit)
    }

    private func keepRunning(_ id: UUID, pid: Int32, startedAt: Date) {
        stopRequested.remove(id)
        // The watcher may already have seen the group end while this was deciding.
        guard processes[id] != nil else { return }
        states[id] = .running(pid: pid, startedAt: startedAt)
    }

    /// Bounded: a fixed number of checks, never a wait on the group's good will.
    private func waitForGroupToEnd(_ group: Int32, within limit: Duration) async -> Bool {
        let attempts = max(1, Int(limit / pollInterval))
        for _ in 0..<attempts {
            if !launcher.isGroupAlive(group) { return true }
            try? await Task.sleep(for: pollInterval)
        }
        return !launcher.isGroupAlive(group)
    }

    static func subject(for service: WorkspaceService) -> ActivitySubject {
        .service(service.workspace.map(ActivityProject.init(workspace:)))
    }

    static func label(for service: WorkspaceService) -> String {
        guard let workspace = service.workspace else { return service.name }
        return "\(service.name) in \(workspace.name)"
    }
}

private extension Duration {
    var formattedSeconds: String {
        let seconds = Int(components.seconds)
        return seconds == 1 ? "1 second" : "\(seconds) seconds"
    }
}
