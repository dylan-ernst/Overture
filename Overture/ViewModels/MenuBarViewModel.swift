import Foundation
import Observation

/// Drives the popover: every service, grouped by the project it belongs to, with a search
/// and a running or stopped filter.
@MainActor
@Observable
final class MenuBarViewModel {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case running = "Running"
        case stopped = "Stopped"

        var id: String { rawValue }
    }

    var query = ""
    var filter: Filter = .all
    /// Group ids the user folded away. Kept for as long as the app runs, so the popover
    /// opens the way it was left.
    var collapsedGroups: Set<String> = []

    private let coordinator: ScanCoordinator
    private let settings: AppSettings
    private let runner: ServiceRunner?

    init(coordinator: ScanCoordinator, settings: AppSettings, runner: ServiceRunner? = nil) {
        self.coordinator = coordinator
        self.settings = settings
        self.runner = runner
    }

    /// Every group before the search and filter apply.
    func groups(for workspaces: [Workspace]) -> [ServiceGroup] {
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
        let groups = ServiceGrouping.groups(workspaces: summaries, live: coordinator.visibleServices)
        return settings.hideInactiveWorkspacesInPopover ? Self.hidingInactiveWorkspaces(groups) : groups
    }

    /// Drops workspace cards with nothing up. Applied before the search and filter, so the
    /// header, segment counts and footer all count only what the popover can show. A failed
    /// service keeps its workspace, so a start that just went wrong is never hidden.
    nonisolated static func hidingInactiveWorkspaces(_ groups: [ServiceGroup]) -> [ServiceGroup] {
        groups.filter { group in
            guard group.kind == .workspace else { return true }
            return group.rows.contains { row in
                if case .failed = row.status { return true }
                return row.status.isUp
            }
        }
    }

    /// What the popover draws, after the search and the filter.
    func visibleGroups(from groups: [ServiceGroup]) -> [ServiceGroup] {
        Self.narrow(groups, query: query, filter: filter)
    }

    /// A group with nothing left is dropped, except that an empty workspace still shows
    /// while nothing narrows the list, so a workspace that was just made is not invisible.
    /// A search that matches a group's name keeps every row in it.
    nonisolated static func narrow(_ groups: [ServiceGroup], query: String, filter: Filter) -> [ServiceGroup] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isNarrowing = !needle.isEmpty || filter != .all

        return groups.compactMap { group in
            let titleMatches = !needle.isEmpty && group.title.lowercased().contains(needle)
            let rows = group.rows.filter { row in
                let passesFilter = switch filter {
                case .all: true
                case .running: row.status.isUp
                case .stopped: !row.status.isUp
                }
                let passesSearch = needle.isEmpty || titleMatches || row.searchHaystack.contains(needle)
                return passesFilter && passesSearch
            }
            if rows.isEmpty && (isNarrowing || !group.rows.isEmpty) { return nil }
            return group.with(rows: rows)
        }
    }

    func toggleCollapsed(_ group: ServiceGroup) {
        if collapsedGroups.contains(group.id) {
            collapsedGroups.remove(group.id)
        } else {
            collapsedGroups.insert(group.id)
        }
    }

    /// For the menu bar label: what is listening right now.
    var totalServiceCount: Int {
        coordinator.visibleServices.count
    }

    var hiddenBackgroundCount: Int {
        coordinator.backgroundServices.count
    }

    var showsAllPorts: Bool {
        get { settings.showAllPorts }
        set { settings.showAllPorts = newValue }
    }

    var conflicts: [PortConflict] { coordinator.relevantConflicts }

    var showsCount: Bool { settings.showPortCountInMenuBar }

    var isRefreshing: Bool { coordinator.isRefreshing }

    var lastErrorMessage: String? { coordinator.lastErrorMessage }
}
