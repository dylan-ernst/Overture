import SwiftUI

struct MainWindowView: View {
    static let windowID = "devnest.main"

    let environment: AppEnvironment

    @State private var selection: MainSection = .overview

    /// SwiftUI owns whether the sidebar is showing.
    ///
    /// Left unbound, `NavigationSplitView` decides for itself that the sidebar is visible,
    /// while AppKit restores the collapsed state it autosaved under
    /// "NSSplitView Subview Frames devnest.main". The two then disagree by one state, so a
    /// toggle animates toward one answer and corrects to the other: a slow partial slide,
    /// a snap, then a fast finish. Binding it leaves one source of truth.
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
        } detail: {
            // The animation belongs on the pane that changes, not on the split view. Put
            // it on the whole window and it is also in scope for the sidebar's own slide,
            // so two curves run over the same geometry at once.
            detail
                .frame(minWidth: 620)
                .animation(Theme.Motion.standard, value: selection)
        }
        .navigationTitle(selection.title)
        .toolbar { toolbarContent }
        .terminationConfirmation(environment.actions)
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Monitor") {
                ForEach(MainSection.navigable) { section in
                    sidebarRow(section)
                }
            }

            Section {
                sidebarRow(.settings)
            }
        }
        .navigationSplitViewColumnWidth(
            min: Theme.Size.sidebarMinimumWidth,
            ideal: Theme.Size.sidebarWidth,
            max: Theme.Size.sidebarMaximumWidth
        )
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

    /// The tag must be the outermost modifier on the row.
    ///
    /// `.badge()` applied after `.tag()` discards the tag, and a row with no tag cannot be
    /// selected: measured on the backing table as `selectedRow == -1` for every badged row,
    /// which is why every section except Settings, the only one without a badge, was dead.
    private func sidebarRow(_ section: MainSection) -> some View {
        Label(section.title, systemImage: section.symbolName)
            .badge(badge(for: section))
            .tag(section)
    }

    /// Nil rather than zero, so a section with nothing to report shows no empty bubble.
    private func badge(for section: MainSection) -> Text? {
        let count = switch section {
        case .ports: environment.coordinator.visibleServices.count
        case .overview: environment.coordinator.relevantConflicts.count
        default: 0
        }

        return count > 0 ? Text("\(count)") : nil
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
