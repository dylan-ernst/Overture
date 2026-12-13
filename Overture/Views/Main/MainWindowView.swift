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
        // No title bar band: the window style hides it, the sidebar runs the full height
        // with the window controls over it, and each screen draws its own header row with
        // the sidebar toggle and refresh in it.
        splitView
            .frame(minWidth: minimumWidth)
            .navigationTitle(selection.title)
            .terminationConfirmation(environment.actions)
            // Feeds the Docker screen and the sidebar count. Gated on the window being on
            // screen, since this view, and so this task, outlives the window closing.
            .task {
                await environment.dockerModel.poll(while: { Self.isMainWindowVisible })
            }
            // The same gate for the Homebrew screen and its count.
            .task {
                await environment.homebrewModel.poll(while: { Self.isMainWindowVisible })
            }
            // `initial` covers the window being built because of the request.
            .onChange(of: environment.requestedSection, initial: true) { _, requested in
                guard let requested else { return }
                selection = requested
                environment.requestedSection = nil
            }
    }

    /// The toggle and refresh every section header carries.
    private var chrome: SectionChrome {
        SectionChrome(
            isSidebarShown: isSidebarShown,
            isRefreshing: environment.coordinator.isRefreshing,
            toggleSidebar: {
                withAnimation(Theme.Motion.standard) {
                    columnVisibility = isSidebarShown ? .detailOnly : .all
                }
            },
            refresh: {
                Task { await environment.coordinator.refresh() }
            }
        )
    }

    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                // The column would otherwise add its own built in toggle to the toolbar.
                // There is one toggle and it lives in each section header.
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
        }
        // Nothing lives in a toolbar any more, so it must not claim a band at the top.
        .toolbar(.hidden, for: .windowToolbar)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.hairline) {
                sidebarBrand
                    .padding(.bottom, Theme.Spacing.large)

                ForEach(MainSection.allCases) { section in
                    sidebarRow(section)
                }
            }
            .padding(.horizontal, Theme.Spacing.small + Theme.Spacing.hairline)
            .padding(.top, Theme.Size.sectionHeaderTopInset)
        }
        .scrollIndicators(.never)
        // Uncovers the sidebar column's own `NSVisualEffectView`. Without this the list
        // paints an opaque background over it and the translucency never shows.
        .scrollContentBackground(.hidden)
        .background(Theme.Surface.sidebarSheen)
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

    /// The wordmark at the top of the sidebar, on the same line as the section header's
    /// title across the window.
    ///
    /// A template image tinted with the primary label colour, like the watermark: the
    /// artwork is light text on transparent, so drawn as is it would vanish in light mode.
    private var sidebarBrand: some View {
        Image("SidebarWordmark")
            .resizable()
            .scaledToFit()
            .foregroundStyle(.primary)
            .frame(height: Theme.Size.sidebarWordmarkHeight)
            .padding(.horizontal, Theme.Spacing.small)
            .frame(height: Theme.Size.sectionHeaderRowHeight)
            .accessibilityLabel("Overture")
            .accessibilityAddTraits(.isHeader)
    }

    /// A plain button rather than a `List` row, so the selected row can be the neutral
    /// rounded fill of the design instead of the system's accent highlight.
    private func sidebarRow(_ section: MainSection) -> some View {
        let isSelected = selection == section

        return Button {
            selection = section
        } label: {
            HStack(spacing: Theme.Spacing.medium) {
                Image(systemName: section.symbolName)
                    .font(.system(size: Theme.Size.sidebarRowIcon, weight: .regular))
                    .frame(width: Theme.Size.sidebarRowIconColumn)
                    .foregroundStyle(isSelected ? .primary : .secondary)

                Text(section.title)
                    .font(Theme.Typography.sidebarRow)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: Theme.Spacing.tight)

                if let count = badgeCount(for: section) {
                    Text("\(count)")
                        .font(Theme.Typography.sidebarBadge)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, Theme.Spacing.small + Theme.Spacing.hairline)
            .frame(height: Theme.Size.sidebarRowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                        .fill(Theme.Surface.sidebarSelection(colorScheme))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityValue(badgeCount(for: section).map { "\($0)" } ?? "")
    }

    /// Nil rather than zero, so a section with nothing to report shows no count.
    private func badgeCount(for section: MainSection) -> Int? {
        let count = switch section {
        case .ports: environment.coordinator.visibleServices.count
        case .overview: environment.coordinator.relevantConflicts.count
        case .docker: environment.dockerModel.count(for: .running)
        case .homebrew: environment.homebrewModel.count(for: .running)
        default: 0
        }

        return count > 0 ? count : nil
    }

    /// Read from AppKit rather than view lifecycle, which a `Window` scene never reports
    /// on close. Minimised counts as not visible.
    static var isMainWindowVisible: Bool {
        NSApp.windows.contains { $0.identifier?.rawValue == windowID && $0.isVisible }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .overview:
            OverviewView(environment: environment, selection: $selection, chrome: chrome)
        case .ports:
            PortsView(environment: environment, chrome: chrome)
        case .settings:
            SettingsView(
                settings: environment.settings,
                coordinator: environment.coordinator,
                launchAtLogin: environment.launchAtLogin,
                alerts: environment.alerts,
                chrome: chrome
            )
        case .workspaces:
            WorkspacesView(environment: environment, chrome: chrome)
        case .logs:
            LogsView(environment: environment, chrome: chrome)
        case .docker:
            DockerView(environment: environment, chrome: chrome)
        case .homebrew:
            HomebrewView(environment: environment, chrome: chrome)
        case .resources:
            ResourcesView(environment: environment, chrome: chrome)
        }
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
