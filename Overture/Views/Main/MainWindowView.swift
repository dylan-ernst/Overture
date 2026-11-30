import SwiftUI

struct MainWindowView: View {
    static let windowID = "overture.main"

    let environment: AppEnvironment

    @Environment(\.colorScheme) private var colorScheme

    @State private var selection: MainSection = .overview

    /// The sidebar is a `NavigationSplitView` column, so AppKit owns the slide and the
    /// detail pane is pushed and pulled rather than uncovered.
    ///
    /// Not persisted, matching Forel. The split view autosaves its own frames under
    /// "NSSplitView Subview Frames overture.main, SidebarNavigationSplitView", and a
    /// stored value restored alongside that gives two restores that can disagree on launch.
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var isSidebarShown: Bool { columnVisibility != .detailOnly }

    /// The window's minimum width, which only applies while the sidebar is showing.
    ///
    /// With the sidebar collapsed the detail pane is the only column, so a minimum here
    /// becomes the detail pane's own floor. Reopening then could not shrink the detail pane
    /// below it: any window under 900 + 197pt, the default size included, held the detail
    /// pane at full width and asked for a wider window, which a `Window` scene never grants.
    /// SwiftUI centred the oversized split view, so both columns sat shifted left by half the
    /// sidebar's width for the whole slide and jumped 98pt into place at the end. Closing
    /// never meets the floor, which is why only opening was broken. Collapsed, the floor is
    /// the detail pane's own `Theme.Size.detailMinimumWidth`.
    private var minimumWidth: CGFloat? {
        isSidebarShown ? Theme.Size.minimumWindowWidth : nil
    }

    var body: some View {
        // The bar is one band across the whole window with both columns beneath it. Nothing
        // paints the band; AppKit fills the title bar with the window's own colour.
        splitView
            .frame(minWidth: minimumWidth)
            .navigationTitle(selection.title)
            .background(WindowBackground(color: Theme.Surface.bar(colorScheme)))
            .background(ContentBelowTitlebar())
            // In the titlebar rather than the toolbar, so the split view cannot drag them.
            .background(TitlebarControls { titlebarControls })
            .terminationConfirmation(environment.actions)
            // `initial` covers the window being built because of the request.
            .onChange(of: environment.requestedSection, initial: true) { _, requested in
                guard let requested else { return }
                selection = requested
                environment.requestedSection = nil
            }
    }

    /// Both glyphs on one row, so the gap between them and the inset from the window
    /// controls are ours to set rather than AppKit's defaults.
    ///
    /// The page title is deliberately not here. It is a real toolbar item, so AppKit lays it
    /// out after this accessory rather than the accessory having to make room for it.
    private var titlebarControls: some View {
        HStack(spacing: Theme.Spacing.toolbarGap) {
            sidebarToggle
            refreshButton
        }
        .padding(.leading, Theme.Spacing.toolbarGap)
        .padding(.trailing, Theme.Spacing.medium)
        .frame(height: Theme.Size.titlebarHeight)
    }

    /// The page title, as the toolbar's one item. With the bar a single band over both
    /// columns (see `ContentBelowTitlebar`) AppKit does not split the toolbar per column, so
    /// the title sits straight after the toggle and refresh and holds that spot whatever the
    /// sidebar does. No divider runs through the bar any more, so there is nothing for it to
    /// overlap. Tracking the divider natively only exists for a full height sidebar, which
    /// is the layout this window deliberately does not use.
    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Text(selection.title)
                .font(Theme.Typography.headerTitle)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                // The column would otherwise add its own built in toggle to the toolbar.
                // There is one toggle and it lives in the titlebar accessory.
                .toolbar(removing: .sidebarToggle)
                // Must be the OUTERMOST modifier on the column. Applied further in it is
                // silently dropped: measured on the backing split view item as
                // `minimumThickness = 140` with no maximum, which is AppKit's default and
                // none of the three values declared here. The column then opened at 140pt
                // and could be dragged arbitrarily wide. Same trap as `.tag()` on a
                // selectable row.
                .navigationSplitViewColumnWidth(
                    min: Theme.Size.sidebarMinimumWidth,
                    ideal: Theme.Size.sidebarWidth,
                    max: Theme.Size.sidebarMaximumWidth
                )
        } detail: {
            detail
            .background {
                Theme.Surface.detail(colorScheme).ignoresSafeArea()
            }
            .frame(
                minWidth: Theme.Size.detailMinimumWidth,
                maxWidth: .infinity,
                maxHeight: .infinity
            )
            // On the pane that changes, not on the split view, so a section change does not
            // also animate the column's geometry.
            .animation(Theme.Motion.standard, value: selection)
            .toolbar { detailToolbar }
        }
    }

    // MARK: Sidebar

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
        // Uncovers the sidebar column's own `NSVisualEffectView`. Without this the list
        // paints an opaque background over it and the translucency never shows.
        .scrollContentBackground(.hidden)
        .background(Theme.Surface.sidebarSheen)
        // No top spacer: with the column starting below the bar, the list's own top inset
        // already keeps the first section header clear of it.
        .safeAreaInset(edge: .bottom) {
            SidebarFooter(coordinator: environment.coordinator)
                // A background takes no space, so the footer and the list keep their exact
                // layout; the guide stands the watermark on the footer's top edge.
                .background(alignment: .top) {
                    SidebarWatermark()
                        .alignmentGuide(.top) { $0[.bottom] }
                }
        }
    }

    /// The tag must be the outermost modifier on the row.
    ///
    /// `.badge()` applied after `.tag()` discards the tag, and a row with no tag cannot be
    /// selected: measured on the backing table as `selectedRow == -1` for every badged row,
    /// which is why every section except Settings, the only one without a badge, was dead.
    private func sidebarRow(_ section: MainSection) -> some View {
        Label(section.title, systemImage: section.symbolName)
            // A badge competes with the title for the row's width, and the longer names
            // wrapped onto a second line rather than the row growing. One line, and the
            // column's minimum width below is what keeps it from truncating instead.
            .lineLimit(1)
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

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .overview:
            OverviewView(environment: environment, selection: $selection)
        case .ports:
            PortsView(environment: environment)
        case .settings:
            SettingsView(settings: environment.settings, coordinator: environment.coordinator)
        case .workspaces:
            WorkspacesView(environment: environment)
        case .docker, .homebrew, .logs:
            PlannedSectionView(section: selection)
        }
    }

    /// Moves the binding and nothing else. The slide itself belongs to the split view.
    private var sidebarToggle: some View {
        Button {
            withAnimation(Theme.Motion.standard) {
                columnVisibility = isSidebarShown ? .detailOnly : .all
            }
        } label: {
            Label("Toggle Sidebar", systemImage: "sidebar.leading")
                .font(.system(size: Theme.Size.toolbarGlyph, weight: .regular))
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .help(isSidebarShown ? "Hide the sidebar" : "Show the sidebar")
        .keyboardShortcut("s", modifiers: [.control, .command])
    }

    private var refreshButton: some View {
        Button {
            Task { await environment.coordinator.refresh() }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
                .font(.system(size: Theme.Size.toolbarGlyph, weight: .regular))
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .help("Scan ports and processes again")
        .disabled(environment.coordinator.isRefreshing)
    }
}

/// The conductor silhouette above the footer. Decoration only: it takes no clicks and is
/// hidden from VoiceOver.
///
/// A template image tinted with the primary label colour, so it is black in light mode and
/// white in dark mode, and kept faint enough to sit under the navigation.
struct SidebarWatermark: View {
    private static let opacity = 0.1

    var body: some View {
        Image("SidebarWatermark")
            .resizable()
            .scaledToFit()
            .foregroundStyle(.primary)
            .opacity(Self.opacity)
            .padding(.horizontal, Theme.Spacing.medium)
            // Width comes from the sidebar and height follows it, so the silhouette scales
            // with the column instead of being squeezed to the footer's height.
            .fixedSize(horizontal: false, vertical: true)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Keeps the refresh state visible without taking a slot in every section.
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
