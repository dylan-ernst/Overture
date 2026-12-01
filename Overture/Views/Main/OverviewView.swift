import SwiftData
import SwiftUI

struct OverviewView: View {
    let environment: AppEnvironment
    @Binding var selection: MainSection
    let chrome: SectionChrome

    @State private var viewModel: OverviewViewModel
    @Query(sort: \Workspace.createdAt) private var workspaces: [Workspace]

    init(environment: AppEnvironment, selection: Binding<MainSection>, chrome: SectionChrome) {
        self.environment = environment
        _selection = selection
        self.chrome = chrome
        _viewModel = State(initialValue: OverviewViewModel(
            coordinator: environment.coordinator,
            settings: environment.settings,
            activity: environment.activity,
            runner: environment.runner
        ))
    }

    var body: some View {
        let cards = viewModel.cards(for: workspaces)

        VStack(spacing: 0) {
            SectionHeader(section: .overview, subtitle: MainSection.overview.subtitle, chrome: chrome)
            scrollingContent(cards)
        }
    }

    private func scrollingContent(_ cards: [OverviewCard]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Overview.sectionSpacing) {
                if let message = viewModel.lastErrorMessage {
                    failureCard(message)
                }
                tiles
                if !viewModel.conflicts.isEmpty {
                    conflictsCard
                }
                servicesSection(cards)
                activitySection
            }
            .padding(Theme.Overview.pagePadding)
        }
        .scrollIndicators(.never)
        .safeAreaInset(edge: .bottom) {
            HiddenPortsFooter(count: viewModel.hiddenBackgroundCount) {
                environment.settings.showAllPorts = true
            }
        }
    }

    // MARK: Scan failure

    /// The overview is the screen the window opens on, so a scan that gave up has to say so
    /// here. Without this the tiles sit at zero and read as a quiet machine.
    private func failureCard(_ message: String) -> some View {
        Card(title: "Scan failed", systemImage: "exclamationmark.triangle.fill") {
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text(message)
                    .font(Theme.Typography.rowSubtitle)
                    .fixedSize(horizontal: false, vertical: true)

                caption(viewModel.hasScanned
                    ? "Everything below is from the last scan that worked."
                    : "Nothing has been read from the machine yet.")

                Button("Try again") {
                    Task { await environment.coordinator.refresh() }
                }
                .buttonStyle(.link)
                .font(Theme.Typography.rowSubtitle)
            }
        }
    }

    // MARK: Tiles

    private var tiles: some View {
        HStack(spacing: Theme.Overview.gridSpacing) {
            StatTile(
                label: "Services",
                value: number(viewModel.services.count),
                symbolName: "point.3.connected.trianglepath.dotted",
                tone: .blue,
                help: "Development services listening right now"
            )
            StatTile(
                label: "Projects",
                value: number(viewModel.projectCount),
                symbolName: "folder",
                tone: .purple,
                help: "Distinct projects behind those services"
            )
            StatTile(
                label: "CPU",
                value: measurement(Format.cpu(viewModel.totalCPUPercent)),
                symbolName: "cpu",
                tone: viewModel.totalCPUPercent > 100 ? .orange : .green,
                help: "CPU across every service, as a share of one core"
            )
            StatTile(
                label: "Memory",
                value: measurement(Format.memory(viewModel.totalMemoryBytes)),
                symbolName: "memorychip",
                tone: .teal,
                help: "Memory in use across every service"
            )
        }
    }

    /// Placeholder shown while the first scan is still running, so no tile claims a zero
    /// it has not measured.
    private static let unknownValue = "..."

    private func number(_ value: Int) -> String {
        viewModel.hasScanned ? "\(value)" : Self.unknownValue
    }

    private func measurement(_ value: String) -> String {
        viewModel.hasScanned ? value : Self.unknownValue
    }

    // MARK: Cards

    private var conflictsCard: some View {
        Card(title: "Port conflicts", systemImage: "exclamationmark.triangle.fill") {
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                ForEach(viewModel.conflicts) { conflict in
                    HStack(spacing: Theme.Spacing.small) {
                        StatusDot(tone: .orange)

                        Text("Port \(conflict.port)")
                            .font(Theme.Typography.rowTitle)

                        Text("held by \(conflict.summary)")
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer()

                        Button("Show in Ports") { selection = .ports }
                            .buttonStyle(.link)
                            .font(Theme.Typography.rowSubtitle)
                    }
                }
            }
        }
    }

    // MARK: Services

    private func servicesSection(_ cards: [OverviewCard]) -> some View {
        let visible = viewModel.visibleCards(from: cards)

        return VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.small) {
                Text(servicesTitle(cards))
                    .font(Theme.Typography.overviewHeading)
                if viewModel.hasScanned {
                    Text("\(visible.count)")
                        .font(Theme.Typography.overviewCount)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                filterMenu
            }

            if !viewModel.hasScanned {
                caption("Reading the machine for the first time.")
            } else if cards.isEmpty {
                caption("No development server is listening. Start one and it appears here within a refresh.")
            } else if visible.isEmpty {
                caption(viewModel.filter == .stopped ? "Nothing is stopped." : "Nothing is running.")
            } else {
                serviceGrid(visible)
            }
        }
    }

    /// "Running services" until a stopped workspace service is on the grid, so the title is
    /// never wrong about what is under it.
    private func servicesTitle(_ cards: [OverviewCard]) -> String {
        switch viewModel.filter {
        case .running: "Running services"
        case .stopped: "Stopped services"
        case .all: cards.allSatisfy(\.status.isUp) ? "Running services" : "Services"
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: Bindable(viewModel).filter) {
                ForEach(ServiceStatusFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(viewModel.filter.title)
                .font(Theme.Typography.statLabel)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("Choose which services to show")
    }

    private func serviceGrid(_ cards: [OverviewCard]) -> some View {
        let controls = ServiceControls(environment: environment, workspaces: workspaces)
        let conflictedPorts = Set(viewModel.conflicts.map(\.port))

        return ServiceCardGrid {
            ForEach(cards) { card in
                OverviewServiceCard(
                    card: card,
                    cpuHistory: viewModel.cpuHistory(for: card),
                    url: card.live.flatMap { environment.actions.url(for: $0) },
                    isConflicted: card.port.map(conflictedPorts.contains) ?? false,
                    isExpanded: viewModel.isExpanded(card),
                    actions: environment.actions,
                    onToggle: {
                        withAnimation(Theme.Motion.standard) { viewModel.toggleExpanded(card) }
                    },
                    onStart: controls.startAction(for: card.workspaceServiceID),
                    onStop: controls.stopAction(live: card.live, workspaceServiceID: card.workspaceServiceID)
                )
            }
        }
        // A card arriving or leaving slides the others to their new places rather than
        // jumping. Keyed on the ids alone, so a scan that only changes numbers animates nothing.
        .animation(Theme.Motion.standard, value: cards.map(\.id))
    }

    // MARK: Activity

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.medium) {
                Text("Recent activity")
                    .font(Theme.Typography.overviewHeading)
                Spacer()
                if viewModel.hasMoreActivity {
                    Button(viewModel.showsAllActivity ? "Show less" : "View all") {
                        withAnimation(Theme.Motion.standard) { viewModel.showsAllActivity.toggle() }
                    }
                    .buttonStyle(.link)
                    .font(Theme.Typography.statLabel)
                    .help(viewModel.showsAllActivity
                        ? "Show only the latest \(OverviewViewModel.activityLimit)"
                        : "Show all \(viewModel.events.count + viewModel.olderEventCount) entries")
                }
                if !viewModel.events.isEmpty {
                    Button("Clear") { viewModel.clearActivity() }
                        .buttonStyle(.link)
                        .font(Theme.Typography.statLabel)
                        .help("Clear the activity list")
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                if viewModel.events.isEmpty {
                    caption("Nothing has happened yet this session.")
                        .padding(.horizontal, Theme.Spacing.medium)
                        .padding(.vertical, Theme.Spacing.medium)
                } else {
                    ForEach(viewModel.events) { event in
                        activityRow(event)
                    }
                }
            }
            .padding(.vertical, Theme.Spacing.tight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(cornerRadius: Theme.Overview.cardRadius)
        }
    }

    private func activityRow(_ event: ActivityEvent) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.small) {
            Image(systemName: event.kind.symbolName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(tone: event.kind.tone))
                .frame(width: 14)
                .accessibilityHidden(true)

            Text(event.message)
                .font(Theme.Typography.activityRow)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(event.message)

            Spacer(minLength: Theme.Spacing.medium)

            Text(Format.relative(event.date))
                .font(Theme.Typography.activityRow.monospacedDigit())
                .foregroundStyle(.secondary)
                .help(event.date.formatted(date: .abbreviated, time: .standard))
        }
        .padding(.horizontal, Theme.Spacing.medium)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.rowSubtitle)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
