import Foundation
import Observation

enum DockerFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case running
    case stopped

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .running: "Running"
        case .stopped: "Stopped"
        }
    }

    func includes(_ container: DockerContainer) -> Bool {
        switch self {
        case .all: true
        case .running: container.state.isUp
        case .stopped: !container.state.isUp
        }
    }
}

/// Docker's state for the Docker screen and the sidebar's running count. One instance lives
/// on `AppEnvironment`; it polls only while the main window is showing, so Docker costs
/// nothing while Overture is just a menu bar icon.
@MainActor
@Observable
final class DockerViewModel {
    /// Nil until the first check has answered, so the screen never states a guess.
    private(set) var status: DockerStatus?
    private(set) var containers: [DockerContainer] = []
    private(set) var listError: String?
    /// The action under way for each container, which disables its buttons meanwhile.
    private(set) var pending: [DockerContainer.ID: DockerContainerAction] = [:]
    /// The last failed action per container, shown on its row until the next try.
    private(set) var actionErrors: [DockerContainer.ID: String] = [:]
    private(set) var isRefreshing = false

    /// The Compose action under way per project name, and the last one that failed.
    private(set) var composePending: [String: DockerComposeAction] = [:]
    private(set) var composeErrors: [String: String] = [:]

    /// The latest reading per running container, and its recent CPU for the sparkline.
    private(set) var stats: [DockerContainer.ID: DockerStats] = [:]
    private(set) var cpuHistory: [DockerContainer.ID: [Double]] = [:]
    private(set) var statsError: String?
    /// Set by the Docker screen while it is showing. `docker stats` takes about two seconds a
    /// call, and only that screen draws the numbers, so the sidebar count does not pay for it.
    var wantsStats = false {
        didSet {
            guard wantsStats != oldValue else { return }
            if !wantsStats { clearStats() }
        }
    }

    static let cpuHistoryLength = 30

    var filter: DockerFilter = .all
    var query = ""

    static let runningInterval: Duration = .seconds(3)
    /// Slower while Docker is down, but still polled, so starting Docker Desktop shows up
    /// here on its own.
    static let idleInterval: Duration = .seconds(5)

    private let client: DockerControlling
    private let activity: ActivityLog

    init(client: DockerControlling, activity: ActivityLog) {
        self.client = client
        self.activity = activity
    }

    // MARK: Derived

    var visibleContainers: [DockerContainer] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return containers
            .filter { filter.includes($0) }
            .filter { container in
                guard !needle.isEmpty else { return true }
                return [container.name, container.image, container.shortID, container.composeProject ?? ""]
                    .contains { $0.lowercased().contains(needle) }
                    || container.publishedPorts.contains { String($0).contains(needle) }
            }
    }

    func count(for filter: DockerFilter) -> Int {
        containers.filter { filter.includes($0) }.count
    }

    var isEmptyBecauseOfFilter: Bool {
        visibleContainers.isEmpty && !containers.isEmpty
    }

    /// The visible containers, grouped into Compose projects and the rest.
    var visibleGroups: (projects: [DockerComposeProject], standalone: [DockerContainer]) {
        DockerComposeProject.group(visibleContainers)
    }

    /// The whole project, not only the containers the filter shows, so its actions and its
    /// "2 of 3 running" always describe every service.
    func fullProject(named name: String) -> DockerComposeProject? {
        DockerComposeProject.group(containers).projects.first { $0.name == name }
    }

    // MARK: Loop

    /// Runs until the calling task is cancelled. `isActive` is asked before each round, and
    /// a round it says no to runs no docker command at all. The main window's content lives
    /// on after the window closes, so its task is never cancelled and this gate is what stops
    /// the work.
    func poll(while isActive: @MainActor () -> Bool) async {
        while !Task.isCancelled {
            if isActive() { await refresh() }
            let interval = status?.isRunning == true ? Self.runningInterval : Self.idleInterval
            try? await Task.sleep(for: interval)
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let previous = status
        let current = await client.status()
        status = current
        recordTransition(from: previous, to: current)

        guard current.isRunning else {
            containers = []
            listError = nil
            clearStats()
            return
        }

        // Side by side: stats takes about two seconds, the list a fraction of that.
        let client = self.client
        let sampleStats = wantsStats
        async let listed = Self.capture { try await client.containers() }
        async let sampled = sampleStats ? Self.capture { try await client.stats() } : nil

        switch await listed {
        case .success(let list):
            containers = Self.sorted(list)
            listError = nil
        case .failure(let error):
            // Keep the last list on screen; the message says it may be stale.
            listError = error.localizedDescription
        }

        switch await sampled {
        case .success(let reading)?:
            record(reading)
        case .failure(let error)?:
            statsError = error.localizedDescription
        case nil:
            break
        }
    }

    /// Turns a throwing call into a value, so two of them can run side by side with `async let`
    /// and each failure is handled on its own.
    private nonisolated static func capture<Value: Sendable>(
        _ work: @Sendable () async throws -> Value
    ) async -> Result<Value, Error> {
        do {
            return .success(try await work())
        } catch {
            return .failure(error)
        }
    }

    /// Keeps a reading only for a container still listed, and history only while it runs.
    private func record(_ reading: [String: DockerStats]) {
        statsError = nil
        var latest: [DockerContainer.ID: DockerStats] = [:]
        var history: [DockerContainer.ID: [Double]] = [:]
        for container in containers where container.state.isUp {
            // `--no-trunc` gives full ids; a CLI that ignores it gives the short form.
            guard let sample = reading[container.id] ?? reading[container.shortID] else { continue }
            latest[container.id] = sample
            history[container.id] = Array(((cpuHistory[container.id] ?? []) + [sample.cpuPercent]).suffix(Self.cpuHistoryLength))
        }
        stats = latest
        cpuHistory = history
    }

    private func clearStats() {
        stats = [:]
        cpuHistory = [:]
        statsError = nil
    }

    /// Running first, then by name, so the list does not reshuffle between polls.
    nonisolated static func sorted(_ containers: [DockerContainer]) -> [DockerContainer] {
        containers.sorted { lhs, rhs in
            if lhs.state.isUp != rhs.state.isUp { return lhs.state.isUp }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Only a change is worth a log entry, and never the first reading.
    private func recordTransition(from previous: DockerStatus?, to current: DockerStatus) {
        guard let previous, previous.isRunning != current.isRunning else { return }
        if case .running(let version) = current {
            activity.record(.info, "Docker is running (engine \(version)).", about: .system)
        } else {
            activity.record(.warning, "Docker stopped answering.", about: .system)
        }
    }

    // MARK: Actions

    func perform(_ action: DockerContainerAction, on container: DockerContainer) async {
        guard pending[container.id] == nil else { return }
        pending[container.id] = action
        actionErrors[container.id] = nil
        defer { pending[container.id] = nil }

        do {
            try await client.perform(action, on: container.id)
            activity.record(.success, "\(action.pastTense) container \(container.name).", about: Self.subject(for: container))
        } catch {
            let message = error.localizedDescription
            actionErrors[container.id] = message
            activity.record(
                .failure,
                "Could not \(action.rawValue) container \(container.name): \(message)",
                about: Self.subject(for: container)
            )
        }
        await refresh()
    }

    func perform(_ action: DockerComposeAction, on project: DockerComposeProject) async {
        guard composePending[project.name] == nil else { return }
        composePending[project.name] = action
        composeErrors[project.name] = nil
        defer { composePending[project.name] = nil }

        do {
            try await client.compose(action, project: project)
            activity.record(.success, "\(action.pastTense) Compose project \(project.name).", about: Self.subject(for: project))
        } catch {
            let message = error.localizedDescription
            composeErrors[project.name] = message
            activity.record(
                .failure,
                "Could not \(action.rawValue) Compose project \(project.name): \(message)",
                about: Self.subject(for: project)
            )
        }
        await refresh()
    }

    static func subject(for project: DockerComposeProject) -> ActivitySubject {
        .service(ActivityProject(
            name: project.name,
            directoryPath: project.workingDirectory ?? "",
            symbolName: "square.stack.3d.up",
            tone: .blue,
            prefersSymbol: true
        ))
    }

    /// Tags the event with the container's name and a box, through the same project tag
    /// the Logs screen already draws.
    static func subject(for container: DockerContainer) -> ActivitySubject {
        .service(ActivityProject(
            name: container.name,
            directoryPath: "",
            symbolName: "shippingbox",
            tone: .blue,
            prefersSymbol: true
        ))
    }
}

/// The logs sheet for one container. Docker's CLI only streams through a process that never
/// exits, so following is a fresh `docker logs --tail` every two seconds, which keeps every
/// call bounded by a timeout.
@MainActor
@Observable
final class DockerLogsViewModel {
    let container: DockerContainer
    private(set) var lines: [DockerLogLine] = []
    private(set) var errorMessage: String?
    private(set) var hasLoaded = false
    var isFollowing = true

    static let lineLimit = 500
    static let followInterval: Duration = .seconds(2)

    private let client: DockerControlling

    init(container: DockerContainer, client: DockerControlling) {
        self.container = container
        self.client = client
    }

    /// Loads once, then keeps loading while following. Ends with the sheet's task.
    func follow() async {
        await load()
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.followInterval)
            if isFollowing, !Task.isCancelled { await load() }
        }
    }

    func load() async {
        do {
            lines = try await client.logs(of: container.id, lines: Self.lineLimit)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        hasLoaded = true
    }

    var text: String {
        lines.map(\.text).joined(separator: "\n")
    }
}
