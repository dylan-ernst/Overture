import Foundation

/// One card on the overview's service grid: a listening process, or a workspace service
/// Overture can start.
struct OverviewCard: Identifiable, Equatable {
    /// Stable across scans, so a card keeps its place and its expansion while its numbers
    /// change. A workspace service is its `serviceID`; anything else is its port, not its
    /// pid, so a server that restarts on the same port is still the same card.
    let id: String
    let title: String
    let port: Int?
    /// What runs behind it, "Vite" or "PostgreSQL", or for a stopped workspace service the
    /// name that the title does not already show.
    let detail: String
    let symbolName: String
    /// The project's own icon, shown in place of the symbol when there is one.
    let faviconURL: URL?
    let tone: AccentTone
    let status: ServiceGroupRow.Status
    let live: DevService?
    let workspaceServiceID: UUID?
    let folder: String?

    /// Only a workspace service carries the command it was launched with.
    var canStart: Bool { workspaceServiceID != nil && !status.isUp }

    /// One line for the details panel and the status dot's tooltip.
    var statusDescription: String {
        switch status {
        case .running:
            guard let live, live.uptime >= 1 else { return "Running" }
            return "Running for \(Format.uptime(live.uptime))"
        case .starting:
            return port.map { "Starting, waiting for port \($0)" } ?? "Starting"
        case .stopping:
            return "Stopping"
        case .stopped:
            return "Stopped"
        case .failed(let message):
            return message
        }
    }
}

/// Which cards the grid shows.
enum ServiceStatusFilter: String, CaseIterable, Identifiable {
    case all
    case running
    case stopped

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All services"
        case .running: "Running"
        case .stopped: "Stopped"
        }
    }

    func includes(_ card: OverviewCard) -> Bool {
        switch self {
        case .all: true
        case .running: card.status.isUp
        case .stopped: !card.status.isUp
        }
    }
}

/// Turns the popover's grouping into the overview's flat grid, so both screens agree on
/// which process belongs to which workspace and each process appears exactly once.
enum OverviewCards {
    /// `favicon` finds a project folder's icon. It is asked only for projects outside a
    /// workspace: a workspace already decided, and may have chosen its symbol instead.
    static func cards(
        from groups: [ServiceGroup],
        favicon: (String) -> URL? = { _ in nil }
    ) -> [OverviewCard] {
        var cards: [OverviewCard] = []
        var usedIDs = Set<String>()

        for group in groups {
            let configuredCount = group.rows.filter { $0.workspaceServiceID != nil }.count
            let groupFavicon: URL? = switch group.kind {
            case .workspace: group.faviconURL
            case .project: group.rows.first?.folder.flatMap(favicon)
            case .other: nil
            }

            for row in group.rows {
                let card: OverviewCard
                if let serviceID = row.workspaceServiceID {
                    card = managedCard(row, serviceID: serviceID, in: group, configuredCount: configuredCount, favicon: groupFavicon)
                } else if let live = row.live {
                    card = liveCard(live, folder: row.folder, favicon: groupFavicon, usedIDs: usedIDs)
                } else {
                    continue
                }
                usedIDs.insert(card.id)
                cards.append(card)
            }
        }
        return cards
    }

    // MARK: Private

    /// A workspace with one service is that service, so the card takes the workspace's name.
    /// With several, the user's own service names ("RevuStudy API") tell them apart.
    private static func managedCard(
        _ row: ServiceGroupRow,
        serviceID: UUID,
        in group: ServiceGroup,
        configuredCount: Int,
        favicon: URL?
    ) -> OverviewCard {
        let isSole = configuredCount == 1
        let title = isSole ? group.title : row.name
        let fallbackDetail = isSole ? row.name : group.title

        return OverviewCard(
            id: row.id,
            title: title,
            port: row.port,
            detail: row.live?.technologyName ?? fallbackDetail,
            symbolName: row.live?.symbolName ?? group.symbolName,
            faviconURL: favicon,
            tone: row.live?.tone ?? group.tone ?? .gray,
            status: row.status,
            live: row.live,
            workspaceServiceID: serviceID,
            folder: row.folder
        )
    }

    /// Two processes on one port, IPv4 and IPv6 from different pids for instance, would
    /// share the port key, so the second takes its pid as well.
    private static func liveCard(_ live: DevService, folder: String?, favicon: URL?, usedIDs: Set<String>) -> OverviewCard {
        var id = "live:\(live.networkProtocol.rawValue):\(live.port)"
        if usedIDs.contains(id) { id += ":\(live.pid)" }

        return OverviewCard(
            id: id,
            title: live.displayName,
            port: live.port,
            detail: live.technologyName,
            symbolName: live.symbolName,
            faviconURL: favicon,
            tone: live.tone,
            status: .running,
            live: live,
            workspaceServiceID: nil,
            folder: folder
        )
    }
}
