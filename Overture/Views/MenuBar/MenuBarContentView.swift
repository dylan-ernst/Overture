import SwiftData
import SwiftUI

/// The popover's content: a header, search and filter, every service grouped by project,
/// and a footer with the totals.
struct MenuBarContentView: View {
    let environment: AppEnvironment
    /// Closes the popover and promotes the app before the window opens, both AppKit jobs.
    let willOpenMainWindow: () -> Void

    @State private var viewModel: MenuBarViewModel
    @Query(sort: \Workspace.createdAt) private var workspaces: [Workspace]
    @Environment(\.openWindow) private var openWindow

    init(environment: AppEnvironment, willOpenMainWindow: @escaping () -> Void) {
        self.environment = environment
        self.willOpenMainWindow = willOpenMainWindow
        _viewModel = State(
            initialValue: MenuBarViewModel(
                coordinator: environment.coordinator,
                settings: environment.settings,
                runner: environment.runner
            )
        )
    }

    var body: some View {
        let allGroups = viewModel.groups(for: workspaces)
        let groups = viewModel.visibleGroups(from: allGroups)

        VStack(alignment: .leading, spacing: 0) {
            header(allGroups)
                .padding(.bottom, Theme.Spacing.medium)

            controls(allGroups)
                .padding(.bottom, Theme.Spacing.small + 2)

            list(groups, isEverythingEmpty: allGroups.isEmpty)

            Divider()
                .padding(.top, Theme.Spacing.small + 2)

            footer(allGroups)
                .padding(.top, Theme.Spacing.small)
        }
        .padding(Theme.Spacing.medium)
        .frame(width: Theme.Size.menuBarWidth)
        .terminationConfirmation(environment.actions)
    }

    // MARK: Header

    private func header(_ groups: [ServiceGroup]) -> some View {
        let rows = groups.flatMap(\.rows)
        let running = rows.filter(\.status.isUp).count

        return HStack(spacing: Theme.Spacing.small + 2) {
            PopoverAppTile()

            VStack(alignment: .leading, spacing: 0) {
                Text("Overture")
                    .font(Theme.Typography.popoverTitle)
                Text("\(running) of \(rows.count) \(rows.count == 1 ? "service" : "services") running")
                    .font(Theme.Typography.popoverSubtitle)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(Theme.Motion.standard, value: rows.count + running)
            }

            Spacer()

            HStack(spacing: Theme.Spacing.tight + 2) {
                PopoverHeaderButton(symbolName: "plus", help: "New workspace") {
                    openMainWindow(at: .workspaces, newWorkspace: true)
                }

                Menu {
                    Toggle(isOn: $viewModel.showsAllPorts) {
                        Text(backgroundToggleTitle)
                    }
                    Divider()
                    Button("Open Overture") { openMainWindow(at: nil) }
                } label: {
                    PopoverHeaderGlyph(symbolName: "slider.horizontal.3")
                }
                // A plain button style keeps the label exactly as drawn, so this matches
                // the buttons beside it.
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("View options")

                PopoverHeaderButton(symbolName: "gearshape", help: "Settings") {
                    openMainWindow(at: .settings)
                }
            }
        }
    }

    /// Says how many are hidden, so the filter is never silent.
    private var backgroundToggleTitle: String {
        let count = viewModel.hiddenBackgroundCount
        guard !viewModel.showsAllPorts, count > 0 else { return "Show Background Ports" }
        return "Show Background Ports (\(count) hidden)"
    }

    /// Search on its own row, the filter under it. Each segment counts what it would show
    /// for the current search, so picking one never lands on a surprise.
    private func controls(_ groups: [ServiceGroup]) -> some View {
        var counts: [MenuBarViewModel.Filter: Int] = [:]
        for filter in MenuBarViewModel.Filter.allCases {
            counts[filter] = MenuBarViewModel.narrow(groups, query: viewModel.query, filter: filter)
                .reduce(0) { $0 + $1.rows.count }
        }

        return VStack(spacing: Theme.Spacing.small) {
            PopoverSearchField(placeholder: "Search projects, services, ports…", text: $viewModel.query)
            PopoverSegmentedFilter(selection: $viewModel.filter, counts: counts)
        }
    }

    // MARK: List

    @ViewBuilder
    private func list(_ groups: [ServiceGroup], isEverythingEmpty: Bool) -> some View {
        if let message = viewModel.lastErrorMessage {
            MenuBarNotice(symbolName: "exclamationmark.triangle.fill", tone: .red, text: message)
                .padding(.bottom, Theme.Spacing.small)
        }

        if groups.isEmpty {
            Text(emptyMessage(isEverythingEmpty: isEverythingEmpty))
                .font(Theme.Typography.popoverRowDetail)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, Theme.Spacing.section)
        } else {
            ScrollView {
                VStack(spacing: Theme.Spacing.small) {
                    ForEach(groups) { group in
                        PopoverGroupCard(
                            group: group,
                            isCollapsed: viewModel.collapsedGroups.contains(group.id),
                            onToggle: {
                                withAnimation(Theme.Motion.standard) { viewModel.toggleCollapsed(group) }
                            },
                            row: { rowView($0) }
                        )
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: Theme.Size.menuBarMaxListHeight)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func rowView(_ row: ServiceGroupRow) -> PopoverServiceRow {
        let managed = row.workspaceServiceID.flatMap(workspaceService)
        return PopoverServiceRow(
            row: row,
            url: row.live.flatMap { environment.actions.url(for: $0) },
            isConflicted: row.port.map { port in viewModel.conflicts.contains { $0.port == port } } ?? false,
            actions: environment.actions,
            onStart: managed.map { service in { Task { await environment.lifecycle.start(service) } } },
            onStop: stopAction(for: row, managed: managed)
        )
    }

    /// Overture stops what it started through the runner, which owns the whole process
    /// group. Anything else goes through the guarded single process stop.
    private func stopAction(for row: ServiceGroupRow, managed: WorkspaceService?) -> (() -> Void)? {
        if let managed, environment.runner.isActive(managed) {
            let id = managed.serviceID
            return { Task { await environment.runner.stop(id) } }
        }
        if let live = row.live {
            return { Task { await environment.actions.requestTermination(of: live) } }
        }
        return nil
    }

    private func workspaceService(_ id: UUID) -> WorkspaceService? {
        for workspace in workspaces {
            if let service = workspace.services.first(where: { $0.serviceID == id }) { return service }
        }
        return nil
    }

    private func emptyMessage(isEverythingEmpty: Bool) -> String {
        if isEverythingEmpty { return "Nothing is listening right now." }
        if !viewModel.query.isEmpty { return "Nothing matches that search." }
        switch viewModel.filter {
        case .all: return "Nothing is listening right now."
        case .running: return "Nothing is running."
        case .stopped: return "Nothing is stopped."
        }
    }

    // MARK: Footer

    private func footer(_ groups: [ServiceGroup]) -> some View {
        let rows = groups.flatMap(\.rows)
        let running = rows.filter(\.status.isUp).count

        return HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "chart.bar")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            Text("\(rows.count) \(rows.count == 1 ? "service" : "services")  •  \(running) running")
                .font(Theme.Typography.popoverControl)
                .contentTransition(.numericText())
                .animation(Theme.Motion.standard, value: rows.count + running)

            if !viewModel.conflicts.isEmpty {
                let count = viewModel.conflicts.count
                Text("•  \(count) port conflict\(count == 1 ? "" : "s")")
                    .font(Theme.Typography.popoverControl)
                    .foregroundStyle(Color(tone: .orange))
            }

            Spacer()

            MenuBarActionButton(
                title: "Refresh",
                symbolName: "arrow.clockwise",
                isBusy: viewModel.isRefreshing
            ) {
                Task { await environment.coordinator.refresh() }
            }

            MenuBarActionButton(title: "Quit Overture", symbolName: "power") {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    // MARK: Navigation

    private func openMainWindow(at section: MainSection?, newWorkspace: Bool = false) {
        environment.requestedSection = section
        environment.requestsNewWorkspace = newWorkspace
        willOpenMainWindow()
        openWindow(id: MainWindowView.windowID)
    }
}

/// Inline notice used for errors and warnings inside the popover, so a failure is never silent.
struct MenuBarNotice: View {
    let symbolName: String
    let tone: AccentTone
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.small) {
            Image(systemName: symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(tone: tone))

            Text(text)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(Color(tone: tone).opacity(0.1))
        }
    }
}
