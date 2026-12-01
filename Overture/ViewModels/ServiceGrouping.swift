import Foundation

/// One card in the popover: a workspace, a project that is running without one, or the
/// services that belong to no project at all.
struct ServiceGroup: Identifiable, Equatable {
    enum Kind: Equatable {
        case workspace
        case project
        case other
    }

    let id: String
    let kind: Kind
    let title: String
    let symbolName: String
    /// The workspace's favicon, when it shows one instead of its symbol.
    var faviconURL: URL? = nil
    let tone: AccentTone?
    let rows: [ServiceGroupRow]
    /// Every service in the group, kept when a filter narrows `rows`, so the header count
    /// does not change under the user as they type.
    let serviceCount: Int

    func with(rows newRows: [ServiceGroupRow]) -> ServiceGroup {
        ServiceGroup(
            id: id, kind: kind, title: title, symbolName: symbolName,
            faviconURL: faviconURL, tone: tone, rows: newRows, serviceCount: serviceCount
        )
    }
}

struct ServiceGroupRow: Identifiable, Equatable {
    enum Status: Equatable {
        case running
        /// Overture started it and its expected port is not listening yet.
        case starting
        case stopping
        case stopped
        case failed(String)

        /// Something is, or is still, holding on.
        var isUp: Bool {
            switch self {
            case .running, .starting, .stopping: true
            case .stopped, .failed: false
            }
        }
    }

    let id: String
    let name: String
    let port: Int?
    let status: Status
    /// The listening process, when there is one.
    let live: DevService?
    /// The workspace service this row stands for, when it is one.
    let workspaceServiceID: UUID?
    /// The folder this row's project lives in, for Open Project Folder.
    let folder: String?

    /// Text the search field matches against.
    var searchHaystack: String {
        [name, port.map(String.init) ?? "", live?.searchHaystack ?? "", folder ?? ""]
            .joined(separator: " ")
            .lowercased()
    }
}

/// A workspace as the grouping needs it: plain values, so the rules can be tested without
/// a SwiftData store.
struct WorkspaceSummary: Equatable {
    struct Service: Equatable {
        let id: UUID
        let name: String
        let expectedPort: Int?
        let state: ServiceRunner.State?
    }

    let id: String
    let name: String
    let directory: String
    let symbolName: String
    var faviconURL: URL? = nil
    let tone: AccentTone
    let services: [Service]
}

/// Decides which card every service goes in. Each listening process appears exactly once.
enum ServiceGrouping {
    static func groups(workspaces: [WorkspaceSummary], live: [DevService]) -> [ServiceGroup] {
        var claimed = Set<String>()
        var groups: [ServiceGroup] = []

        for workspace in workspaces {
            var rows: [ServiceGroupRow] = []

            for service in workspace.services {
                let match = liveMatch(for: service, in: workspace, live: live, claimed: claimed)
                if let match { claimed.insert(match.id) }
                rows.append(row(for: service, in: workspace, match: match))
            }

            // Running from the workspace's folder but not one of its configured services,
            // for example a workspace whose services have not been set up yet.
            let extras = live
                .filter { !claimed.contains($0.id) && belongs($0, to: workspace.directory) }
                .sorted { $0.port < $1.port }
            for service in extras {
                claimed.insert(service.id)
                rows.append(liveRow(service))
            }

            groups.append(ServiceGroup(
                id: "workspace:\(workspace.id)",
                kind: .workspace,
                title: workspace.name,
                symbolName: workspace.symbolName,
                faviconURL: workspace.faviconURL,
                tone: workspace.tone,
                rows: rows,
                serviceCount: rows.count
            ))
        }

        let unclaimed = live.filter { !claimed.contains($0.id) }

        let byProject = Dictionary(grouping: unclaimed.compactMap { service in
            service.project.map { (project: $0, service: service) }
        }) { $0.project.root }

        let projectGroups: [ServiceGroup] = byProject
            .map { root, entries -> ServiceGroup in
                let rows = entries.map(\.service).sorted { $0.port < $1.port }.map(liveRow)
                return ServiceGroup(
                    id: "project:\(root)",
                    kind: .project,
                    title: entries[0].project.displayName,
                    symbolName: "folder",
                    tone: nil,
                    rows: rows,
                    serviceCount: rows.count
                )
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        groups += projectGroups

        let loose = unclaimed.filter { $0.project == nil }.sorted { $0.port < $1.port }
        if !loose.isEmpty {
            groups.append(ServiceGroup(
                id: "other",
                kind: .other,
                title: "Other Services",
                symbolName: "terminal",
                tone: nil,
                rows: loose.map(liveRow),
                serviceCount: loose.count
            ))
        }

        return groups
    }

    // MARK: Private

    /// The process on the service's expected port, when it is this service. A process from
    /// another folder on that port is someone else's, unless Overture started this service
    /// and is still tracking it.
    private static func liveMatch(
        for service: WorkspaceSummary.Service,
        in workspace: WorkspaceSummary,
        live: [DevService],
        claimed: Set<String>
    ) -> DevService? {
        guard let port = service.expectedPort else { return nil }
        let isOurs = service.state?.isActive ?? false
        return live.first { candidate in
            candidate.port == port
                && !claimed.contains(candidate.id)
                && (isOurs || belongs(candidate, to: workspace.directory))
        }
    }

    private static func belongs(_ service: DevService, to directory: String) -> Bool {
        guard let root = service.project?.root, !directory.isEmpty else { return false }
        return WorkspaceDraft.normalize(root) == WorkspaceDraft.normalize(directory)
    }

    private static func row(
        for service: WorkspaceSummary.Service,
        in workspace: WorkspaceSummary,
        match: DevService?
    ) -> ServiceGroupRow {
        ServiceGroupRow(
            id: "service:\(service.id.uuidString)",
            name: service.name,
            port: match?.port ?? service.expectedPort,
            status: status(of: service, match: match),
            live: match,
            workspaceServiceID: service.id,
            folder: workspace.directory
        )
    }

    private static func status(of service: WorkspaceSummary.Service, match: DevService?) -> ServiceGroupRow.Status {
        switch service.state {
        case .running?:
            // Without an expected port there is nothing to wait for, so it is simply running.
            return match != nil || service.expectedPort == nil ? .running : .starting
        case .stopping?:
            return .stopping
        case .failedToStart(let message)?:
            return .failed("Could not start. \(message)")
        case .waiting?:
            return .starting
        case .skipped(let reason)?:
            return .failed("Not started. \(reason)")
        case .exited(let exit, _, let lastOutput)? where !exit.succeeded:
            return .failed(failureText(exit, lastOutput: lastOutput))
        default:
            // Started outside Overture, in Terminal for instance, still counts as running.
            return match != nil ? .running : .stopped
        }
    }

    private static func failureText(_ exit: ServiceExit, lastOutput: String) -> String {
        let how: String
        switch exit {
        case .exited(let code): how = "Exited with code \(code)"
        case .signalled(let signal): how = "Ended by signal \(signal)"
        }
        guard let last = lastOutput.split(separator: "\n").last else { return how }
        return "\(how): \(last)"
    }

    /// The group already names the project, so the row names what is running.
    private static func liveRow(_ service: DevService) -> ServiceGroupRow {
        ServiceGroupRow(
            id: "live:\(service.id)",
            name: service.technologyName,
            port: service.port,
            status: .running,
            live: service,
            workspaceServiceID: nil,
            folder: service.project?.root
        )
    }
}
