import SwiftUI

struct OverviewView: View {
    let environment: AppEnvironment
    @Binding var selection: MainSection

    @State private var viewModel: OverviewViewModel

    init(environment: AppEnvironment, selection: Binding<MainSection>) {
        self.environment = environment
        _selection = selection
        _viewModel = State(initialValue: OverviewViewModel(
            coordinator: environment.coordinator,
            settings: environment.settings,
            activity: environment.activity
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.large) {
                if let message = viewModel.lastErrorMessage {
                    failureCard(message)
                }
                tiles
                if !viewModel.conflicts.isEmpty {
                    conflictsCard
                }
                runningCard
                activityCard
            }
            .padding(Theme.Spacing.section)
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
        HStack(spacing: Theme.Spacing.medium) {
            StatTile(
                value: number(viewModel.services.count),
                caption: viewModel.services.count == 1 ? "development service" : "development services",
                symbolName: "point.3.connected.trianglepath.dotted",
                tone: .blue
            )
            StatTile(
                value: number(viewModel.projectCount),
                caption: viewModel.projectCount == 1 ? "project" : "projects",
                symbolName: "folder.fill",
                tone: .purple
            )
            StatTile(
                value: measurement(Format.cpu(viewModel.totalCPUPercent)),
                caption: "CPU across services",
                symbolName: "cpu",
                tone: viewModel.totalCPUPercent > 100 ? .orange : .green
            )
            StatTile(
                value: measurement(Format.memory(viewModel.totalMemoryBytes)),
                caption: "memory across services",
                symbolName: "memorychip",
                tone: .teal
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

    @ViewBuilder
    private var runningCard: some View {
        Card(title: "Running now", systemImage: "bolt.fill") {
            if !viewModel.hasScanned {
                caption("Reading the machine for the first time.")
            } else if viewModel.services.isEmpty {
                caption("No development server is listening. Start one and it appears here within a refresh.")
            } else {
                VStack(spacing: Theme.Spacing.hairline) {
                    ForEach(viewModel.highlights) { service in
                        ServiceRow(
                            service: service,
                            isConflicted: viewModel.conflicts.contains { $0.port == service.port },
                            style: .full,
                            actions: environment.actions
                        )
                    }
                }

                if viewModel.overflowCount > 0 {
                    Button("See all \(viewModel.services.count) services") { selection = .ports }
                        .buttonStyle(.link)
                        .font(Theme.Typography.rowSubtitle)
                        .padding(.top, Theme.Spacing.tight)
                }
            }
        }
    }

    @ViewBuilder
    private var activityCard: some View {
        Card(title: "Recent activity", systemImage: "clock.arrow.circlepath") {
            if viewModel.events.isEmpty {
                caption("Nothing has happened yet this session.")
            } else {
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    ForEach(viewModel.events) { event in
                        activityRow(event)
                    }
                }

                HStack(spacing: Theme.Spacing.small) {
                    if viewModel.olderEventCount > 0 {
                        Text("\(viewModel.olderEventCount) older \(viewModel.olderEventCount == 1 ? "entry" : "entries") not shown")
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(.tertiary)
                    }

                    Spacer()

                    Button("Clear") { viewModel.clearActivity() }
                        .buttonStyle(.link)
                        .font(Theme.Typography.rowSubtitle)
                }
                .padding(.top, Theme.Spacing.tight)
            }
        }
    }

    private func activityRow(_ event: ActivityEvent) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.small) {
            Image(systemName: event.kind.symbolName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(tone: event.kind.tone))
                .frame(width: 12)

            Text(event.message)
                .font(Theme.Typography.rowSubtitle)
                .lineLimit(2)

            Spacer(minLength: Theme.Spacing.small)

            Text(Format.relative(event.date))
                .font(Theme.Typography.metric)
                .foregroundStyle(.tertiary)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.rowSubtitle)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
