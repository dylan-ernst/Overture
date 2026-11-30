import Foundation
import Observation

/// What the overview screen reads.
///
/// The screen only lays out what this exposes, so the decisions about what is worth showing,
/// and what is not yet known, can be tested without opening a window.
@MainActor
@Observable
final class OverviewViewModel {
    /// How many activity entries the card shows. The log itself keeps more.
    nonisolated static let activityLimit = 8

    private let coordinator: ScanCoordinator
    private let settings: AppSettings
    private let activity: ActivityLog
    private let runner: ServiceRunner?

    /// Which cards the grid shows.
    var filter: ServiceStatusFilter = .all
    /// Card ids the user opened. Kept by id, so a scan that changes a card's numbers, or
    /// moves it, never closes it.
    var expandedCards: Set<String> = []
    /// The activity card shows the latest few until the user asks for the rest.
    var showsAllActivity = false

    init(
        coordinator: ScanCoordinator,
        settings: AppSettings,
        activity: ActivityLog,
        runner: ServiceRunner? = nil
    ) {
        self.coordinator = coordinator
        self.settings = settings
        self.activity = activity
        self.runner = runner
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

    /// Every card before the filter: what is listening, plus workspace services that are
    /// stopped but can be started again.
    func cards(for workspaces: [Workspace]) -> [OverviewCard] {
        let summaries = workspaces.map { workspace in
            WorkspaceSummary(
                id: workspace.directoryPath,
                name: workspace.name,
                directory: workspace.directoryPath,
                symbolName: workspace.symbolName,
                faviconURL: workspace.shownFaviconURL,
                tone: workspace.tone,
                services: workspace.orderedServices.map { service in
                    WorkspaceSummary.Service(
                        id: service.serviceID,
                        name: service.name,
                        expectedPort: service.expectedPort,
                        state: runner?.state(of: service)
                    )
                }
            )
        }
        let groups = ServiceGrouping.groups(workspaces: summaries, live: services)
        return OverviewCards.cards(from: groups) { FaviconCache.shared.favicon(in: $0) }
    }

    func visibleCards(from cards: [OverviewCard]) -> [OverviewCard] {
        cards.filter(filter.includes)
    }

    func isExpanded(_ card: OverviewCard) -> Bool {
        expandedCards.contains(card.id)
    }

    func toggleExpanded(_ card: OverviewCard) {
        if expandedCards.contains(card.id) {
            expandedCards.remove(card.id)
        } else {
            expandedCards.insert(card.id)
        }
    }

    /// Real readings from the scan loop, oldest first. Empty for a card with no process.
    func cpuHistory(for card: OverviewCard) -> [Double] {
        guard let live = card.live else { return [] }
        return coordinator.cpuHistory.values(for: live.id)
    }

    var events: [ActivityEvent] {
        showsAllActivity ? activity.events : Array(activity.events.prefix(Self.activityLimit))
    }

    /// Entries the card is not showing right now.
    var olderEventCount: Int { max(0, activity.events.count - events.count) }

    /// True when there is more than the short list, so "View all" has something to show.
    var hasMoreActivity: Bool { activity.events.count > Self.activityLimit }

    func clearActivity() {
        activity.clear()
        showsAllActivity = false
    }
}
