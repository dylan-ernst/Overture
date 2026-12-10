import Foundation
import Observation

enum HomebrewFilter: String, CaseIterable, Identifiable, Sendable {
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

    func includes(_ service: HomebrewService) -> Bool {
        switch self {
        case .all: true
        case .running: service.isUp
        case .stopped: !service.isUp
        }
    }
}

/// Homebrew's services for the Homebrew screen and the sidebar's running count. One instance
/// lives on `AppEnvironment`; it polls only while the main window is showing, so Homebrew
/// costs nothing while Overture is just a menu bar icon.
@MainActor
@Observable
final class HomebrewViewModel {
    /// Nil until the first check has answered, so the screen never states a guess.
    private(set) var listing: HomebrewListing?
    /// The action under way for each service, which disables its buttons meanwhile.
    private(set) var pending: [HomebrewService.ID: HomebrewServiceAction] = [:]
    /// The last failed action per service, shown on its row until the next try.
    private(set) var actionErrors: [HomebrewService.ID: String] = [:]
    private(set) var isRefreshing = false

    var filter: HomebrewFilter = .all
    var query = ""

    /// Each check starts Homebrew's Ruby, about a second of CPU, and services rarely change
    /// on their own, so this is slower than Docker. An action refreshes straight after.
    static let interval: Duration = .seconds(10)

    private let client: HomebrewControlling
    private let activity: ActivityLog

    init(client: HomebrewControlling, activity: ActivityLog) {
        self.client = client
        self.activity = activity
    }

    // MARK: Derived

    var services: [HomebrewService] { listing?.services ?? [] }

    var visibleServices: [HomebrewService] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return services
            .filter { filter.includes($0) }
            .filter { service in
                guard !needle.isEmpty else { return true }
                return [service.name, service.command ?? ""].contains { $0.lowercased().contains(needle) }
            }
    }

    func count(for filter: HomebrewFilter) -> Int {
        services.filter { filter.includes($0) }.count
    }

    var isEmptyBecauseOfFilter: Bool {
        visibleServices.isEmpty && !services.isEmpty
    }

    // MARK: Loop

    /// Runs until the calling task is cancelled. `isActive` is asked before each round, and a
    /// round it says no to runs no brew command at all. The main window's content outlives
    /// the window closing, so this gate is what stops the work.
    func poll(while isActive: @MainActor () -> Bool) async {
        while !Task.isCancelled {
            if isActive() { await refresh() }
            try? await Task.sleep(for: Self.interval)
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let latest = await client.listing()
        listing = HomebrewListing(
            installations: latest.installations,
            services: Self.sorted(latest.services, installations: latest.installations),
            failures: latest.failures
        )
    }

    /// By install, then running first, then by name, so the list does not reshuffle between polls.
    nonisolated static func sorted(_ services: [HomebrewService], installations: [HomebrewInstallation]) -> [HomebrewService] {
        let order = Dictionary(uniqueKeysWithValues: installations.enumerated().map { ($1.prefix, $0) })
        return services.sorted { lhs, rhs in
            let lhsOrder = order[lhs.prefix] ?? Int.max
            let rhsOrder = order[rhs.prefix] ?? Int.max
            if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
            if lhs.isUp != rhs.isUp { return lhs.isUp }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: Actions

    func perform(_ action: HomebrewServiceAction, on service: HomebrewService) async {
        guard pending[service.id] == nil else { return }
        pending[service.id] = action
        actionErrors[service.id] = nil
        defer { pending[service.id] = nil }

        do {
            try await client.perform(action, on: service)
            activity.record(.success, "\(action.pastTense) Homebrew service \(service.name).", about: Self.subject(for: service))
        } catch {
            let message = error.localizedDescription
            actionErrors[service.id] = message
            activity.record(
                .failure,
                "Could not \(action.rawValue) Homebrew service \(service.name): \(message)",
                about: Self.subject(for: service)
            )
        }
        await refresh()
    }

    /// Tags the event with the service's name and a mug, through the same project tag the
    /// Logs screen already draws.
    static func subject(for service: HomebrewService) -> ActivitySubject {
        .service(ActivityProject(
            name: service.name,
            directoryPath: "",
            symbolName: "mug",
            tone: .orange,
            prefersSymbol: true
        ))
    }
}
