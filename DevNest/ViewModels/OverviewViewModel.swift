import Foundation
import Observation

/// What the overview screen reads.
///
/// The screen only lays out what this exposes, so the decisions about what is worth showing,
/// and what is not yet known, can be tested without opening a window.
@MainActor
@Observable
final class OverviewViewModel {
    /// How many services the running card lists before it hands off to the Ports screen.
    nonisolated static let highlightLimit = 5

    /// How many activity entries the card shows. The log itself keeps more.
    nonisolated static let activityLimit = 8

    private let coordinator: ScanCoordinator
    private let settings: AppSettings
    private let activity: ActivityLog

    init(coordinator: ScanCoordinator, settings: AppSettings, activity: ActivityLog) {
        self.coordinator = coordinator
        self.settings = settings
        self.activity = activity
    }

    var services: [DevService] { coordinator.visibleServices }

    var conflicts: [PortConflict] { coordinator.relevantConflicts }

    var lastErrorMessage: String? { coordinator.lastErrorMessage }

    /// False until the first scan lands. Without it the screen would state a confident zero
    /// during the moment it takes to read the machine, which reads as "nothing is running"
    /// rather than "not known yet".
    var hasScanned: Bool { coordinator.snapshot.capturedAt != .distantPast }

    /// Ports held back by the relevance filter. Zero when the user asked to see everything.
    var hiddenBackgroundCount: Int {
        settings.showAllPorts ? 0 : coordinator.backgroundServices.count
    }

    /// Distinct projects behind the visible services. Two servers from one repo count once.
    var projectCount: Int {
        Set(services.compactMap { $0.project?.root }).count
    }

    var totalCPUPercent: Double { services.reduce(0) { $0 + $1.cpuPercent } }

    var totalMemoryBytes: UInt64 { services.reduce(0) { $0 + $1.residentMemoryBytes } }

    var highlights: [DevService] { Self.highlights(from: services) }

    /// Services the running card did not have room for.
    var overflowCount: Int { max(0, services.count - highlights.count) }

    var events: [ActivityEvent] { Array(activity.events.prefix(Self.activityLimit)) }

    var olderEventCount: Int { max(0, activity.events.count - Self.activityLimit) }

    func clearActivity() { activity.clear() }

    /// The few services worth the space on a summary screen.
    ///
    /// Named projects first, then anything a framework was recognized for, then the rest,
    /// because a row the user can name is the one they are looking for. Ordered by port
    /// inside each group rather than by CPU: this list redraws on every scan, and a row
    /// that swaps places under the cursor is worse than a row that is not the busiest.
    nonisolated static func highlights(
        from services: [DevService],
        limit: Int = highlightLimit
    ) -> [DevService] {
        guard limit > 0 else { return [] }

        let byPort: (DevService, DevService) -> Bool = { $0.port < $1.port }
        let named = services.filter { $0.project != nil }
        let recognized = services.filter { $0.project == nil && $0.framework != nil }
        let rest = services.filter { $0.project == nil && $0.framework == nil }

        let ranked = named.sorted(by: byPort) + recognized.sorted(by: byPort) + rest.sorted(by: byPort)
        return Array(ranked.prefix(limit))
    }
}
