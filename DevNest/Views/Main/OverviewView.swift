import SwiftUI

struct OverviewView: View {
    let environment: AppEnvironment
    @Binding var selection: MainSection

    private var snapshot: SystemSnapshot { environment.coordinator.snapshot }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.large) {
                tiles
                if !snapshot.conflicts.isEmpty { conflictsCard }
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
                value: "\(snapshot.services.count)",
                caption: snapshot.services.count == 1 ? "listening port" : "listening ports",
                symbolName: "point.3.connected.trianglepath.dotted",
                tone: .blue
            )
            StatTile(
                value: "\(snapshot.recognizedServices.count)",
                caption: "recognized services",
                symbolName: "sparkle.magnifyingglass",
                tone: .purple
            )
            StatTile(
                value: Format.cpu(snapshot.totalCPUPercent),
                caption: "CPU across services",
                symbolName: "cpu",
                tone: snapshot.totalCPUPercent > 100 ? .orange : .green
            )
            StatTile(
                value: Format.memory(snapshot.totalMemoryBytes),
                caption: "memory across services",
                symbolName: "memorychip",
                tone: .teal
            )
        }
    }

    private var conflictsCard: some View {
        Card(title: "Port conflicts", systemImage: "exclamationmark.triangle.fill") {
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                ForEach(snapshot.conflicts) { conflict in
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
            if snapshot.services.isEmpty {
                Text("No development server is listening. Start one and it appears here within a refresh.")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(topServices) { service in
                        ServiceRow(
                            service: service,
                            isConflicted: snapshot.conflicts.contains { $0.port == service.port },
                            style: .full,
                            actions: environment.actions
                        )
                    }
                }

                if snapshot.services.count > topServices.count {
                    Button("See all \(snapshot.services.count) ports") { selection = .ports }
                        .buttonStyle(.link)
                        .font(Theme.Typography.rowSubtitle)
                        .padding(.top, Theme.Spacing.tight)
                }
            }
        }
    }

    private var topServices: [DevService] {
        let recognized = snapshot.services.filter { $0.framework != nil }
        let rest = snapshot.services.filter { $0.framework == nil }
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
