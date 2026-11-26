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

    private let scanner: SystemScanning
    private let settings: AppSettings
    private let activity: ActivityLog
    private var loopTask: Task<Void, Never>?
    private var hasCompletedFirstScan = false

    /// Idle tick while automatic refresh is switched off, so turning it back on is noticed.
    private let idleTick = Duration.seconds(5)

    init(scanner: SystemScanning, settings: AppSettings, activity: ActivityLog) {
        self.scanner = scanner
        self.settings = settings
        self.activity = activity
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
            try? await Task.sleep(for: interval)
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
            lastErrorMessage = nil
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            lastErrorMessage = message
            activity.record(.failure, "Scan failed: \(message)")
        }
    }

    private func recordChanges(from old: SystemSnapshot, to new: SystemSnapshot) {
        guard hasCompletedFirstScan else {
            hasCompletedFirstScan = true
            activity.record(.info, "Found \(new.services.count) listening ports.")
            for conflict in new.conflicts {
                activity.record(.warning, "Port \(conflict.port) is held by \(conflict.summary).")
            }
            return
        }

        let oldIDs = Set(old.services.map(\.id))
        let newIDs = Set(new.services.map(\.id))

        for service in new.services where !oldIDs.contains(service.id) {
            activity.record(.success, "\(service.displayName) started listening on port \(service.port).")
        }

        for service in old.services where !newIDs.contains(service.id) {
            activity.record(.info, "\(service.displayName) on port \(service.port) stopped listening.")
        }

        let oldConflictPorts = Set(old.conflicts.map(\.port))
        for conflict in new.conflicts where !oldConflictPorts.contains(conflict.port) {
            activity.record(.warning, "Port \(conflict.port) is held by \(conflict.summary).")
        }
    }
}
