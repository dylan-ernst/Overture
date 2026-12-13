import SwiftUI

/// Every spacing, radius and type size in Overture comes from here, so the whole app
/// re-skins or re-scales from one file.
enum Theme {
    enum Spacing {
        static let hairline: CGFloat = 2
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let section: CGFloat = 24
    }

    enum Radius {
        static let small: CGFloat = 6
        static let medium: CGFloat = 10
        static let large: CGFloat = 14
    }

    enum Size {
        static let menuBarWidth: CGFloat = 390
        static let menuBarMaxListHeight: CGFloat = 400
        /// The popover's square header buttons.
        static let popoverHeaderButton: CGFloat = 26
        /// The popover's search and filter rows.
        static let popoverControlHeight: CGFloat = 28
        /// Fixed port column, so pills and actions line up down the whole popover.
        static let popoverPortColumn: CGFloat = 54
        static let popoverRowIcon: CGFloat = 16
        /// The wordmark atop the popover header, about 82pt wide from the 284x90 artwork.
        static let popoverWordmarkHeight: CGFloat = 26
        static let iconTile: CGFloat = 26
        static let statusDot: CGFloat = 7
        static let minimumWindowWidth: CGFloat = 900
        static let minimumWindowHeight: CGFloat = 560
        /// A range rather than one pinned value, so the split view owns its own geometry
        /// and nothing re-asserts an exact width over an animation in flight. This is also
        /// what gives the divider back its drag handle.
        static let sidebarMinimumWidth: CGFloat = 180
        static let sidebarWidth: CGFloat = 196
        static let sidebarMaximumWidth: CGFloat = 260
        static let detailMinimumWidth: CGFloat = 620
        /// Space above the section header and the sidebar's brand row, below the window's
        /// safe area. The window has no title bar band, so this is what keeps the header
        /// clear of the window controls when the sidebar is hidden.
        static let sectionHeaderTopInset: CGFloat = 16
        /// The section header row and the sidebar's brand row share this height, so the
        /// logo and the page title sit on one line across the window.
        static let sectionHeaderRowHeight: CGFloat = 38
        /// The header's square buttons and the section icon beside them.
        static let sectionHeaderTile: CGFloat = 32
        static let sectionHeaderGlyph: CGFloat = 15
        static let sidebarRowHeight: CGFloat = 34
        /// The wordmark's drawn height, inside the 38pt brand row. Its artwork is 284x90 at
        /// 2x, so this draws it about 114pt wide.
        static let sidebarWordmarkHeight: CGFloat = 36
        static let sidebarRowIcon: CGFloat = 16
        /// Fixed icon column, so every row's title starts at the same x.
        static let sidebarRowIconColumn: CGFloat = 22
    }

    /// The overview dashboard's compact cards and grid.
    enum Overview {
        static let pagePadding: CGFloat = 20
        static let sectionSpacing: CGFloat = 20
        static let cardPadding: CGFloat = 11
        static let cardRadius: CGFloat = 11
        static let gridSpacing: CGFloat = 12
        /// Narrowest a service card gets before the grid drops a column: two columns at the
        /// default window, one with a narrow detail pane, three on a wide window.
        static let minimumColumnWidth: CGFloat = 290
        static let maximumColumns = 3
        static let iconTile: CGFloat = 30
        static let actionHeight: CGFloat = 26
        /// Wide enough for "100.0%", so every card's sparkline starts at the same x.
        static let cpuValueWidth: CGFloat = 42
        static let sparklineWidth: CGFloat = 28
        static let sparklineHeight: CGFloat = 10
    }

    /// The Logs screen's list, tabs and header buttons.
    enum Logs {
        static let cardRadius: CGFloat = 14
        static let listInset: CGFloat = 8
        static let rowHeight: CGFloat = 44
        static let rowHorizontalPadding: CGFloat = 14
        static let kindGlyph: CGFloat = 17
        static let kindColumn: CGFloat = 22
        /// Fixed, so every tag starts at the same x down the list.
        static let tagColumn: CGFloat = 190
        static let tagHeight: CGFloat = 26
        static let tagIcon: CGFloat = 15
        /// Wide enough for "59m ago" and "3h 05m ago".
        static let timeColumn: CGFloat = 78
        static let controlHeight: CGFloat = 38
        static let tabHorizontalPadding: CGFloat = 18
        static let headerButtonGlyph: CGFloat = 14
        static let liveDot: CGFloat = 8
    }

    /// The Docker screen's container list and its logs sheet.
    enum Docker {
        static let cardRadius: CGFloat = 14
        static let listInset: CGFloat = 8
        static let rowHorizontalPadding: CGFloat = 12
        /// Fixed columns, so ports, CPU, memory and buttons line up down the list.
        static let portColumn: CGFloat = 130
        static let cpuColumn: CGFloat = 84
        static let memoryColumn: CGFloat = 70
        static let actionColumn: CGFloat = 96
        /// A project's services sit under its header, inset by this much.
        static let projectIndent: CGFloat = 16
        static let projectIcon: CGFloat = 28
        static let maximumPortPills = 2
        static let logsSheetWidth: CGFloat = 760
        static let logsSheetHeight: CGFloat = 500
    }

    /// The CPU & Memory page's process list.
    enum Resources {
        static let cardRadius = Docker.cardRadius
        static let listInset = Docker.listInset
        static let rowHorizontalPadding = Docker.rowHorizontalPadding
        static let rowHeight: CGFloat = 36
        /// Fixed columns, so figures line up down the list.
        static let pidColumn: CGFloat = 64
        static let userColumn: CGFloat = 96
        static let cpuColumn: CGFloat = 76
        static let memoryColumn: CGFloat = 84
        static let swatchColumn: CGFloat = 16
    }

    /// The Homebrew screen shares the Docker screen's card and row geometry, so the two read
    /// as one family.
    enum Homebrew {
        static let cardRadius = Docker.cardRadius
        static let listInset = Docker.listInset
        static let rowHorizontalPadding = Docker.rowHorizontalPadding
        static let portColumn = Docker.portColumn
        static let actionColumn = Docker.actionColumn
        static let maximumPortPills = Docker.maximumPortPills
    }

    /// The popover's whole-machine CPU and memory bars.
    enum Usage {
        static let barHeight: CGFloat = 10
        static let barRadius: CGFloat = 3
        /// Fixed columns, so both bars start and end at the same x.
        static let titleColumn: CGFloat = 50
        static let summaryColumn: CGFloat = 82
        static let rowSpacing: CGFloat = 9
        /// The hairline between neighbouring segments.
        static let segmentGap: CGFloat = 1
        /// Narrowest a non-empty segment is drawn, so a sliver can still be found and hovered.
        static let minimumSegment: CGFloat = 4
        /// Segments other than the hovered one fade to this, so it stands out.
        static let unhoveredOpacity: Double = 0.45
        /// The bar's one colour, strongest shade first: projects, apps, then what macOS keeps.
        static let shadeOpacities: [Double] = [1.0, 0.7, 0.5, 0.34, 0.2]
        static let tooltipGap: CGFloat = 5
        static let swatch: CGFloat = 8
        /// Segments resizing as a new sample arrives.
        static let valueAnimation = Animation.easeInOut(duration: 0.35)
    }

    enum Typography {
        static let rowTitle = Font.system(size: 13, weight: .medium)
        static let rowSubtitle = Font.system(size: 11, weight: .regular)
        static let metric = Font.system(size: 11, weight: .regular, design: .monospaced)
        static let sectionTitle = Font.system(size: 11, weight: .semibold)
        static let cardValue = Font.system(size: 26, weight: .semibold, design: .rounded)
        static let cardCaption = Font.system(size: 11, weight: .regular)
        static let tag = Font.system(size: 9, weight: .semibold)
        static let sectionHeaderTitle = Font.system(size: 20, weight: .bold)
        static let sectionHeaderSubtitle = Font.system(size: 12, weight: .regular)
        static let sidebarRow = Font.system(size: 14, weight: .regular)
        static let sidebarBadge = Font.system(size: 11, weight: .medium).monospacedDigit()

        static let overviewHeading = Font.system(size: 15, weight: .semibold)
        static let overviewCount = Font.system(size: 13, weight: .regular).monospacedDigit()
        static let statLabel = Font.system(size: 12, weight: .regular)
        static let statValue = Font.system(size: 20, weight: .semibold).monospacedDigit()
        static let serviceCardTitle = Font.system(size: 15, weight: .medium)
        static let serviceCardDetail = Font.system(size: 12, weight: .regular).monospacedDigit()
        static let serviceCardMetric = Font.system(size: 11.5, weight: .regular).monospacedDigit()
        static let serviceCardAction = Font.system(size: 12, weight: .medium)
        static let activityRow = Font.system(size: 12, weight: .regular)

        static let logMessage = Font.system(size: 13, weight: .regular)
        static let logTag = Font.system(size: 12, weight: .regular)
        static let logTime = Font.system(size: 12, weight: .regular).monospacedDigit()
        static let logControl = Font.system(size: 13, weight: .regular)
        static let logHeaderButton = Font.system(size: 13, weight: .medium)
        static let dockerLog = Font.system(size: 11.5, weight: .regular, design: .monospaced)

        static let popoverSubtitle = Font.system(size: 11, weight: .regular)
        static let popoverControl = Font.system(size: 11.5, weight: .medium)
        static let groupTitle = Font.system(size: 13, weight: .semibold)
        static let groupCount = Font.system(size: 11, weight: .regular)
        static let popoverRowName = Font.system(size: 12, weight: .regular)
        static let popoverRowDetail = Font.system(size: 12, weight: .regular)
        static let portPill = Font.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit()
        static let usageTitle = Font.system(size: 11.5, weight: .medium)
        static let usageSummary = Font.system(size: 11, weight: .medium).monospacedDigit()
        static let usageTooltipName = Font.system(size: 11.5, weight: .semibold)
        static let usageTooltipAmount = Font.system(size: 11.5, weight: .regular).monospacedDigit()
        static let usageTooltipDetail = Font.system(size: 10.5, weight: .regular)
    }

    /// Every surface colour in the window, so the whole app re-skins from one place.
    ///
    /// macOS 14 has no Liquid Glass: `glassEffect` and its relatives are macOS 26 and the
    /// SDK this project is capped at does not define them, so they will not compile even
    /// behind an availability check. The sidebar's translucency here is the real native
    /// thing instead, the split view column's own `NSVisualEffectView`, uncovered by
    /// hiding the list's opaque background, with a faint sheen laid over it.
    enum Surface {
        /// Laid over the sidebar's vibrancy for the glassy highlight.
        static let sidebarSheen = LinearGradient(
            colors: [Color.white.opacity(0.10), Color.white.opacity(0.02), .clear],
            startPoint: .top,
            endPoint: .bottom
        )

        /// The selected sidebar row's rounded fill: a neutral step over the glass rather
        /// than the accent colour.
        static func sidebarSelection(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)
        }

        /// Where the detail pane's gradient starts, at the top of the window.
        static func top(_ scheme: ColorScheme) -> Color {
            scheme == .dark
                ? Color(red: 0.125, green: 0.133, blue: 0.153)
                : Color(red: 0.960, green: 0.965, blue: 0.975)
        }

        /// The detail pane: darker and glossier than the glass beside it, so the two read
        /// as different materials rather than one flat surface.
        static func detail(_ scheme: ColorScheme) -> LinearGradient {
            let bottom: Color = scheme == .dark
                ? Color(red: 0.063, green: 0.067, blue: 0.082)
                : Color(red: 0.898, green: 0.906, blue: 0.925)
            return LinearGradient(colors: [top(scheme), bottom], startPoint: .top, endPoint: .bottom)
        }

        /// The sheen that makes the bar read as glossy rather than flat. It belongs to the
        /// bar alone: a second one at the top of the detail pane would sit directly under
        /// this one and read as a double ramp.
        static func gloss(_ scheme: ColorScheme) -> LinearGradient {
            LinearGradient(
                colors: [Color.white.opacity(scheme == .dark ? 0.07 : 0.55), .clear],
                startPoint: .top,
                endPoint: .center
            )
        }

        /// Cards have to stay clear of the pane they now sit on, so their fill is defined
        /// against it rather than taken from `controlBackgroundColor`, which in dark mode
        /// is close enough to the gradient above to make a card disappear.
        static func card(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(white: 1.0).opacity(0.065) : Color.white.opacity(0.80)
        }

        /// The popover's port pills. System purple is too dark to read on the dark card, so
        /// dark mode takes a lighter lavender.
        static func portPill(_ scheme: ColorScheme) -> Color {
            scheme == .dark
                ? Color(red: 0.80, green: 0.67, blue: 1.00)
                : Color(red: 0.50, green: 0.29, blue: 0.84)
        }

        /// The usage bars' one colour: the port pills' lavender, so the popover keeps a
        /// single accent.
        static func usageTint(_ scheme: ColorScheme) -> Color {
            portPill(scheme)
        }

        /// The empty part of a usage bar.
        static func usageTrackFill(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06)
        }

        /// A selected log row: a blue wash, as in the reference, rather than the gray
        /// the sidebar uses.
        static func logSelection(_ scheme: ColorScheme) -> Color {
            Color.blue.opacity(scheme == .dark ? 0.20 : 0.12)
        }

        static func logTag(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
        }

        static func logTabSelection(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.08)
        }

        /// The Live button's tint. Teal reads as "on" without competing with the green dot.
        static func liveAccent(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(red: 0.45, green: 0.75, blue: 0.85) : Color.teal
        }

        static func cardStroke(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.09)
        }
    }

    enum Motion {
        /// Used for every state change in the app so transitions feel like one system.
        static let standard = Animation.easeInOut(duration: 0.18)
    }
}

extension Color {
    /// Resolves a semantic tone to a system color, so light and dark mode are handled by macOS.
    init(tone: AccentTone) {
        switch tone {
        case .blue: self = .blue
        case .teal: self = .teal
        case .green: self = .green
        case .mint: self = .mint
        case .orange: self = .orange
        case .red: self = .red
        case .purple: self = .purple
        case .pink: self = .pink
        case .yellow: self = .yellow
        case .gray: self = .secondary
        }
    }
}
