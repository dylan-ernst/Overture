import Foundation
import Observation

/// Owns the refresh loop and the single snapshot every screen reads from.
///
/// One scanner, one timer, one copy of the truth: the menu bar and the main window show the
/// same numbers because they observe the same object.
@MainActor
@Observable
final class ScanCoordinator {
    private(set) var snapshot: SystemSnapshot = .empty
    private(set) var isRefreshing = false
    private(set) var lastErrorMessage: String?
    /// Recent CPU readings per service, filled by the same loop as the snapshot so the two
    /// always describe the same scans.
    private(set) var cpuHistory = CPUHistory()

    private let scanner: SystemScanning
    private let settings: AppSettings
    private let activity: ActivityLog
    private let currentUser: String
    private var loopTask: Task<Void, Never>?
    private var hasCompletedFirstScan = false

    /// Idle tick while automatic refresh is switched off, so turning it back on is noticed.
    private let idleTick = Duration.seconds(5)

    /// Longest the loop sleeps without re-reading the refresh interval.
    private let sleepSlice = Duration.seconds(1)

    init(
        scanner: SystemScanning,
        settings: AppSettings,
        activity: ActivityLog,
        currentUser: String = NSUserName()
    ) {
        self.scanner = scanner
        self.settings = settings
        self.activity = activity
        self.currentUser = currentUser
    }

    /// The user's own development work. This is what Overture is for.
    var developerServices: [DevService] {
        snapshot.services.filter { ServiceFilter.isDeveloperService($0, currentUser: self.currentUser) }
    }

    /// Everything else that happens to hold a port: GUI apps, sync agents, macOS itself.
    var backgroundServices: [DevService] {
        snapshot.services.filter { !ServiceFilter.isDeveloperService($0, currentUser: self.currentUser) }
    }

    /// What the interface shows, which is the developer list unless the user asked for all of it.
    var visibleServices: [DevService] {
        settings.showAllPorts ? snapshot.services : developerServices
    }

    /// A conflict is only worth reporting when it involves something the user can see. A
    /// clash between two background agents is not their problem, but Control Center sitting
    /// on port 5000 in front of a Flask server very much is.
    var relevantConflicts: [PortConflict] {
        let visibleIDs = Set(visibleServices.map(\.id))
        return snapshot.conflicts.filter { conflict in
            conflict.services.contains { visibleIDs.contains($0.id) }
        }
    }

    func start() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            await self?.runLoop()
        }
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
    }

    /// Runs until the task is cancelled, which happens when the app shuts the loop down.
    private func runLoop() async {
        while !Task.isCancelled {
            guard let interval = settings.refreshInterval.duration else {
                try? await Task.sleep(for: idleTick)
                continue
            }

            await refresh()
            await wait(for: interval)
        }
    }

    /// Sleeps in slices and gives up the wait as soon as the chosen interval changes.
    ///
    /// Sleeping the whole interval in one go would ignore the setting for as long as the
    /// old one had left to run: switching from every minute to every two seconds would
    /// appear to do nothing for most of a minute. The remaining time only ever shrinks,
    /// so the loop always ends.
    private func wait(for interval: Duration) async {
        var remaining = interval
        while remaining > .zero, !Task.isCancelled {
            guard settings.refreshInterval.duration == interval else { return }

            let slice = min(remaining, sleepSlice)
            do {
                try await Task.sleep(for: slice)
            } catch {
                return
            }
            remaining -= slice
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let next = try await scanner.scan()
            recordChanges(from: snapshot, to: next)
            snapshot = next
            cpuHistory.record(next.services)
            lastErrorMessage = nil
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            lastErrorMessage = message
            activity.record(.failure, "Scan failed: \(message)", about: .system)
        }
    }

    private func recordChanges(from old: SystemSnapshot, to new: SystemSnapshot) {
        let isRelevant: (DevService) -> Bool = { [currentUser] service in
            self.settings.showAllPorts || ServiceFilter.isDeveloperService(service, currentUser: currentUser)
        }

        guard hasCompletedFirstScan else {
            hasCompletedFirstScan = true
            activity.record(.info, "Found \(developerServices.count) development services.", about: .system)
            for conflict in new.conflicts {
                recordConflict(conflict, isRelevant: isRelevant)
            }
            return
        }

        let oldIDs = Set(old.services.map(\.id))
        let newIDs = Set(new.services.map(\.id))

        for service in new.services where !oldIDs.contains(service.id) && isRelevant(service) {
            activity.record(.success, "\(service.displayName) started listening on port \(service.port).", about: .port(service.port))
        }

        for service in old.services where !newIDs.contains(service.id) && isRelevant(service) {
            activity.record(.info, "\(service.displayName) on port \(service.port) stopped listening.", about: .port(service.port))
        }

        let oldConflictPorts = Set(old.conflicts.map(\.port))
        for conflict in new.conflicts where !oldConflictPorts.contains(conflict.port) {
            recordConflict(conflict, isRelevant: isRelevant)
        }
    }

    /// Every conflict is logged, but only one that touches something the user can see is
    /// worth a notification, the same rule `relevantConflicts` applies on screen.
    private func recordConflict(_ conflict: PortConflict, isRelevant: (DevService) -> Bool) {
        let alert: AlertKind? = conflict.services.contains(where: isRelevant) ? .portConflict : nil
        activity.record(.warning, "Port \(conflict.port) is held by \(conflict.summary).", about: .port(conflict.port), alert: alert)
    }
}
