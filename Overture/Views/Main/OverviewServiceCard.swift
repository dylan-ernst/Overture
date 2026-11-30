import SwiftUI

/// One service on the overview grid: what it is, what it is using, four actions, and the
/// details beneath them when opened.
///
/// Folded, every card is the same height whatever it holds, because each line is limited
/// to one and the metric columns are fixed. Clicking the header or the metrics opens it;
/// the action row is outside that area, so pressing an action never opens or closes it.
struct OverviewServiceCard: View {
    let card: OverviewCard
    let cpuHistory: [Double]
    /// Where the browser would open it, nil when it is not a running web server.
    let url: URL?
    let isConflicted: Bool
    let isExpanded: Bool
    let actions: ServiceActions
    let onToggle: () -> Void
    /// Nil unless this is a workspace service Overture can start.
    let onStart: (() -> Void)?
    /// Nil when there is nothing Overture can stop.
    let onStop: (() -> Void)?

    @State private var isHoveringBody = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                header
                metrics
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onToggle)
            .onHover { isHoveringBody = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityDescription)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: isExpanded ? "Hide details" : "Show details", onToggle)

            Divider()
                .opacity(0.6)
                .padding(.top, 10)

            actionRow
                .padding(.top, 7)

            RevealLayout(fraction: isExpanded ? 1 : 0) {
                details
            }
            .clipped()
            .opacity(isExpanded ? 1 : 0)
            .allowsHitTesting(isExpanded)
            .accessibilityHidden(!isExpanded)
        }
        .padding(Theme.Overview.cardPadding)
        .background {
            RoundedRectangle(cornerRadius: Theme.Overview.cardRadius, style: .continuous)
                .fill(Color.primary.opacity(isHoveringBody ? 0.025 : 0))
        }
        .cardSurface(cornerRadius: Theme.Overview.cardRadius)
        .animation(Theme.Motion.standard, value: isHoveringBody)
        .contextMenu { menuItems }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            iconTile

            VStack(alignment: .leading, spacing: 1) {
                Text(card.title)
                    .font(Theme.Typography.serviceCardTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(card.title)

                subtitle
                    .font(Theme.Typography.serviceCardDetail)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 6)

            StatusDot(tone: statusTone, isActive: card.status.isUp)
                .help(card.statusDescription)

            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                .frame(width: 14, height: 14)
                .help(isExpanded ? "Hide details" : "Show details")
        }
    }

    /// The project's favicon when it has one, otherwise the framework's symbol in its colour.
    private var iconTile: some View {
        let favicon = card.faviconURL.flatMap { FaviconCache.shared.image(at: $0) }
        return RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(favicon == nil ? Color(tone: card.tone).opacity(0.14) : Color.primary.opacity(0.06))
            .frame(width: Theme.Overview.iconTile, height: Theme.Overview.iconTile)
            .overlay {
                if let favicon {
                    // Fill the whole tile edge to edge, clipped to its corners.
                    Image(nsImage: favicon)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: Theme.Overview.iconTile, height: Theme.Overview.iconTile)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                } else {
                    Image(systemName: card.symbolName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color(tone: card.tone))
                }
            }
            .accessibilityHidden(true)
    }

    /// ":5173 · Vite", the port in blue, or orange when another process shares it.
    private var subtitle: Text {
        let detail = Text(card.detail).foregroundStyle(.secondary)
        guard let port = card.port else { return detail }
        let portText = Text(verbatim: ":\(port)")
            .foregroundStyle(isConflicted ? Color(tone: .orange) : Color(tone: .blue))
        return portText + Text(verbatim: " · ").foregroundStyle(.tertiary) + detail
    }

    // MARK: Metrics

    /// Three fixed columns, so CPU, memory and uptime sit at the same x on every card.
    private var metrics: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                metricIcon("cpu")
                Text(Format.cpu(card.live?.cpuPercent ?? 0))
                    .frame(width: Theme.Overview.cpuValueWidth, alignment: .leading)
                Sparkline(values: cpuHistory)
                    .frame(width: Theme.Overview.sparklineWidth, height: Theme.Overview.sparklineHeight)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help("CPU usage over the last \(cpuHistory.count) \(cpuHistory.count == 1 ? "scan" : "scans")")

            HStack(spacing: 5) {
                metricIcon("memorychip")
                Text(Format.memory(card.live?.residentMemoryBytes ?? 0))
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .help("Memory in use")

            HStack(spacing: 5) {
                metricIcon("clock")
                Text(uptimeText)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .help("Running time")
        }
        .font(Theme.Typography.serviceCardMetric)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .opacity(card.live == nil ? 0.5 : 1)
    }

    private func metricIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 10, weight: .medium))
            .accessibilityHidden(true)
    }

    private var uptimeText: String {
        guard let live = card.live else { return "Off" }
        return Format.uptime(live.uptime)
    }

    // MARK: Actions

    private var actionRow: some View {
        HStack(spacing: 0) {
            CardActionButton(symbolName: "globe", help: url.map { "Open \($0.absoluteString) in your browser" } ?? "Not a running web server") {
                if let live = card.live { actions.openInBrowser(live) }
            }
            .disabled(url == nil)

            CardActionButton(symbolName: "folder", help: card.folder == nil ? "No project folder was found" : "Open the project folder in Finder") {
                openFolder()
            }
            .disabled(card.folder == nil)

            CardActionButton(symbolName: "square.on.square", help: card.port == nil ? "No port to copy" : "Copy \(address)") {
                actions.copy(address, describedAs: address)
            }
            .disabled(card.port == nil)

            Divider()
                .frame(height: 16)
                .padding(.horizontal, 6)

            primaryButton
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        if card.status.isUp || onStart == nil {
            let isStopping = card.status == .stopping
            CardPillButton(
                title: isStopping ? "Stopping" : "Stop",
                symbolName: "stop.fill",
                tone: .red,
                help: isStopping ? "Stopping \(card.title)" : "Stop \(card.title)"
            ) {
                onStop?()
            }
            .disabled(onStop == nil || isStopping)
        } else {
            CardPillButton(title: "Start", symbolName: "play.fill", tone: .green, help: "Start \(card.title) with its saved command") {
                onStart?()
            }
        }
    }

    // MARK: Details

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
                .opacity(0.6)
                .padding(.top, 7)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
                detailRow("Directory", card.folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Not detected", help: card.folder)
                detailRow("PID", card.live.map { String($0.pid) } ?? "Not running")
                detailRow("Address", card.port == nil ? "No port" : address)
                detailRow("Status", card.statusDescription, tone: isFailed ? .red : nil)
            }
            .padding(.top, 9)
            .padding(.bottom, 2)
        }
    }

    private func detailRow(_ label: String, _ value: String, help: String? = nil, tone: AccentTone? = nil) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.tertiary)
                .gridColumnAlignment(.leading)
            Text(value)
                .foregroundStyle(tone.map { Color(tone: $0) } ?? Color.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(help ?? value)
        }
        .font(Theme.Typography.serviceCardDetail)
    }

    // MARK: Menu

    @ViewBuilder
    private var menuItems: some View {
        if let live = card.live, url != nil {
            Button("Open in Browser") { actions.openInBrowser(live) }
        }
        if card.port != nil {
            Button("Copy localhost URL") { actions.copy(address, describedAs: address) }
        }
        if let folder = card.folder {
            Button("Open Project Folder") { openFolder() }
            Button("Copy Project Path") { actions.copy(folder, describedAs: "project path") }
        }
        if let live = card.live {
            Button("Copy Process Details") {
                actions.copy(live.processDetails, describedAs: "process details")
            }
            if live.process != nil {
                Button("Reveal Executable in Finder") { actions.revealInFinder(live) }
            }
        }
        Divider()
        Button(isExpanded ? "Hide Details" : "Show Details", action: onToggle)
        if let onStart, !card.status.isUp {
            Button("Start \(card.title)", action: onStart)
        }
        if let onStop, card.status.isUp, card.status != .stopping {
            Button("Stop \(card.title)", role: .destructive, action: onStop)
        }
    }

    // MARK: Helpers

    /// The full URL for a web server, otherwise host and port, which is what a database
    /// client wants pasted.
    private var address: String {
        url?.absoluteString ?? card.port.map { "localhost:\($0)" } ?? ""
    }

    private func openFolder() {
        guard let folder = card.folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
    }

    private var isFailed: Bool {
        if case .failed = card.status { return true }
        return false
    }

    private var statusTone: AccentTone {
        switch card.status {
        case .running: .green
        case .starting, .stopping: .orange
        case .stopped: .gray
        case .failed: .red
        }
    }

    private var accessibilityDescription: String {
        let port = card.port.map { ", port \($0)" } ?? ""
        return "\(card.title), \(card.detail)\(port), \(card.statusDescription)"
    }
}

/// A quiet icon action filling an equal share of the card's action row.
private struct CardActionButton: View {
    let symbolName: String
    let help: String
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(isHovering && isEnabled ? Color.primary : Color.secondary)
                .opacity(isEnabled ? 1 : 0.35)
                .frame(maxWidth: .infinity)
                .frame(height: Theme.Overview.actionHeight)
                .background {
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .fill(Color.primary.opacity(isHovering && isEnabled ? 0.07 : 0))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
    }
}

/// The card's labelled Stop or Start, tinted so the one consequential action stands apart.
private struct CardPillButton: View {
    let title: String
    let symbolName: String
    let tone: AccentTone
    let help: String
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbolName)
                    .font(.system(size: 8, weight: .bold))
                Text(title)
                    .font(Theme.Typography.serviceCardAction)
            }
            .foregroundStyle(Color(tone: tone))
            .padding(.horizontal, 10)
            .frame(height: Theme.Overview.actionHeight)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                    .fill(Color(tone: tone).opacity(isHovering && isEnabled ? 0.24 : 0.14))
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
    }
}
