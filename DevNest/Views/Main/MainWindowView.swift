import SwiftUI

struct MainWindowView: View {
    static let windowID = "devnest.main"

    let environment: AppEnvironment

    @State private var selection: MainSection = .overview

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
                .frame(minWidth: 620)
        }
        .navigationTitle(selection.title)
        .toolbar { toolbarContent }
        .terminationConfirmation(environment.actions)
        .animation(Theme.Motion.standard, value: selection)
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Monitor") {
                ForEach(MainSection.navigable) { section in
                    Label(section.title, systemImage: section.symbolName)
                        .tag(section)
                        .badge(badge(for: section))
                }
            }

            Section {
                Label(MainSection.settings.title, systemImage: MainSection.settings.symbolName)
                    .tag(MainSection.settings)
            }
        }
        .navigationSplitViewColumnWidth(Theme.Size.sidebarWidth)
        .safeAreaInset(edge: .bottom) {
            SidebarFooter(coordinator: environment.coordinator)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .overview:
            OverviewView(environment: environment, selection: $selection)
        case .ports:
            PortsView(environment: environment)
        case .processes:
            ProcessesView(environment: environment)
        case .settings:
            SettingsView(settings: environment.settings, coordinator: environment.coordinator)
        case .workspaces, .docker, .homebrew, .logs:
            PlannedSectionView(section: selection)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                Task { await environment.coordinator.refresh() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Scan ports and processes again")
            .disabled(environment.coordinator.isRefreshing)
        }
    }

    private func badge(for section: MainSection) -> Int {
        switch section {
        case .ports: environment.coordinator.visibleServices.count
        case .overview: environment.coordinator.relevantConflicts.count
        default: 0
        }
    }
}

/// Keeps the refresh state visible without taking a toolbar slot in every section.
struct SidebarFooter: View {
    let coordinator: ScanCoordinator

    var body: some View {
        HStack(spacing: Theme.Spacing.tight) {
            StatusDot(tone: coordinator.lastErrorMessage == nil ? .green : .red, isActive: coordinator.isRefreshing)

            Text(statusText)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, Theme.Spacing.medium)
        .padding(.vertical, Theme.Spacing.small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusText: String {
        if coordinator.lastErrorMessage != nil { return "Scan failed" }
        if coordinator.isRefreshing { return "Scanning" }
        guard coordinator.snapshot.capturedAt != .distantPast else { return "Waiting for first scan" }
        return "Updated \(Format.relative(coordinator.snapshot.capturedAt))"
    }
}
