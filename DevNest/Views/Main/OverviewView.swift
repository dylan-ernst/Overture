import SwiftUI

struct OverviewView: View {
    let environment: AppEnvironment
    @Binding var selection: MainSection

    private var coordinator: ScanCoordinator { environment.coordinator }
    private var services: [DevService] { coordinator.visibleServices }
    private var conflicts: [PortConflict] { coordinator.relevantConflicts }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.large) {
                tiles
                if !conflicts.isEmpty { conflictsCard }
                runningCard
                activityCard
            }
            .padding(Theme.Spacing.section)
        }
        .scrollIndicators(.never)
    }

    private var tiles: some View {
        HStack(spacing: Theme.Spacing.medium) {
            StatTile(
                value: "\(services.count)",
                caption: services.count == 1 ? "development service" : "development services",
                symbolName: "point.3.connected.trianglepath.dotted",
                tone: .blue
            )
            StatTile(
                value: "\(services.filter { $0.framework != nil }.count)",
                caption: "recognized frameworks",
                symbolName: "sparkle.magnifyingglass",
                tone: .purple
            )
            StatTile(
                value: Format.cpu(totalCPU),
                caption: "CPU across services",
                symbolName: "cpu",
                tone: totalCPU > 100 ? .orange : .green
            )
            StatTile(
                value: Format.memory(totalMemory),
                caption: "memory across services",
                symbolName: "memorychip",
                tone: .teal
            )
        }
    }

    private var totalCPU: Double { services.reduce(0) { $0 + $1.cpuPercent } }

    private var totalMemory: UInt64 { services.reduce(0) { $0 + $1.residentMemoryBytes } }

    private var conflictsCard: some View {
        Card(title: "Port conflicts", systemImage: "exclamationmark.triangle.fill") {
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                ForEach(conflicts) { conflict in
                    HStack(spacing: Theme.Spacing.small) {
                        StatusDot(tone: .orange)
                        Text("Port \(conflict.port)")
                            .font(Theme.Typography.rowTitle)
                        Text("held by \(conflict.summary)")
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Show in Ports") { selection = .ports }
                            .buttonStyle(.link)
                            .font(Theme.Typography.rowSubtitle)
                    }
                }
            }
        }
    }

    private var runningCard: some View {
        Card(title: "Running now", systemImage: "bolt.fill") {
            if services.isEmpty {
                Text("No development server is listening. Start one and it appears here within a refresh.")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(topServices) { service in
                        ServiceRow(
                            service: service,
                            isConflicted: conflicts.contains { $0.port == service.port },
                            style: .full,
                            actions: environment.actions
                        )
                    }
                }

                if services.count > topServices.count {
                    Button("See all \(services.count) services") { selection = .ports }
                        .buttonStyle(.link)
                        .font(Theme.Typography.rowSubtitle)
                        .padding(.top, Theme.Spacing.tight)
                }
            }
        }
    }

    private var topServices: [DevService] {
        let recognized = services.filter { $0.framework != nil }
        let rest = services.filter { $0.framework == nil }
        return Array((recognized + rest).prefix(5))
    }

    private var activityCard: some View {
        Card(title: "Recent activity", systemImage: "clock.arrow.circlepath") {
            if environment.activity.events.isEmpty {
                Text("Nothing has happened yet this session.")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    ForEach(environment.activity.events.prefix(8)) { event in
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
                }
            }
        }
    }
}
