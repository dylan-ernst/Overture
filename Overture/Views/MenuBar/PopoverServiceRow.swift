import SwiftUI

/// One service in the popover: a status dot, what it is, its port, and five actions. The
/// status and address live in the dot's tooltip, so the row stays one compact line. Every
/// row has the same columns, so they line up down the whole list.
struct PopoverServiceRow: View {
    let row: ServiceGroupRow
    /// Where the browser would open it, nil when it is not a web server or is not running.
    let url: URL?
    let isConflicted: Bool
    let actions: ServiceActions
    /// Nil unless this is a workspace service Overture can start.
    let onStart: (() -> Void)?
    /// Nil when there is nothing to stop.
    let onStop: (() -> Void)?

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            StatusDot(tone: statusTone, isActive: row.status.isUp)
                .frame(width: Theme.Size.popoverRowIcon + 2)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .help(statusDescription)

            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(tone: tone))
                .frame(width: Theme.Size.popoverRowIcon)
                .accessibilityHidden(true)

            Text(row.name)
                .font(Theme.Typography.popoverRowName)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(row.name)

            portPill
                .frame(width: Theme.Size.popoverPortColumn, alignment: .leading)

            actionButtons
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, Theme.Spacing.small + 2)
        .padding(.trailing, Theme.Spacing.tight)
        .padding(.vertical, Theme.Spacing.hairline)
        .background(Color.primary.opacity(isHovering ? 0.04 : 0))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityDescription)
    }

    // MARK: Columns

    @ViewBuilder
    private var portPill: some View {
        if let port = row.port {
            let pillColor = isConflicted ? Color(tone: .orange) : Theme.Surface.portPill(colorScheme)
            Text(verbatim: ":\(port)")
                .font(Theme.Typography.portPill)
                .foregroundStyle(pillColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(pillColor.opacity(row.status.isUp ? 0.18 : 0.10)))
                .opacity(row.status.isUp ? 1 : 0.7)
                .help(isConflicted ? "More than one process is listening on port \(port)." : "Port \(port)")
        } else {
            Color.clear.frame(height: 1)
        }
    }

    /// What the old status column said, now the dot's tooltip.
    private var statusDescription: String {
        switch row.status {
        case .running:
            "Running at " + (url?.absoluteString ?? row.port.map { "localhost:\($0)" } ?? "an unknown address")
        case .starting: "Starting…"
        case .stopping: "Stopping…"
        case .stopped: "Stopped"
        case .failed(let message): "Failed: \(message)"
        }
    }

    // MARK: Actions

    /// Always five slots, disabled rather than missing, so the columns hold.
    private var actionButtons: some View {
        HStack(spacing: 0) {
            RowIconButton(symbolName: "arrow.up.forward.square", help: url == nil ? "Not a running web server" : "Open in browser", glyphSize: 12) {
                if let live = row.live { actions.openInBrowser(live) }
            }
            .disabled(url == nil)

            RowIconButton(symbolName: "doc.on.doc", help: "Copy localhost URL", glyphSize: 12) {
                copyURL()
            }
            .disabled(row.port == nil)

            RowIconButton(symbolName: "folder", help: "Open project folder", glyphSize: 12) {
                openFolder()
            }
            .disabled(row.folder == nil)

            if row.status.isUp || onStart == nil {
                RowIconButton(symbolName: "stop.circle", help: "Stop \(row.name)", tone: .red, glyphSize: 12) {
                    onStop?()
                }
                .disabled(onStop == nil || row.status == .stopping)
            } else {
                RowIconButton(symbolName: "play.circle", help: "Start \(row.name)", tone: .green, glyphSize: 12) {
                    onStart?()
                }
            }

            Menu {
                menuItems
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        if let live = row.live, url != nil {
            Button("Open in Browser") { actions.openInBrowser(live) }
        }
        if row.port != nil {
            Button("Copy localhost URL") { copyURL() }
        }
        if let folder = row.folder {
            Button("Open Project Folder") { openFolder() }
            Button("Copy Project Path") { actions.copy(folder, describedAs: "project path") }
        }
        if let live = row.live {
            Button("Copy Process Details") {
                actions.copy(live.processDetails, describedAs: "process details")
            }
            if live.process != nil {
                Button("Reveal Executable in Finder") { actions.revealInFinder(live) }
            }
        }
        if onStart != nil || onStop != nil {
            Divider()
        }
        if let onStart, !row.status.isUp {
            Button("Start \(row.name)", action: onStart)
        }
        if let onStop, row.status.isUp, row.status != .stopping {
            Button("Stop \(row.name)", role: .destructive, action: onStop)
        }
    }

    private func copyURL() {
        guard let port = row.port else { return }
        let text = url?.absoluteString ?? "localhost:\(port)"
        actions.copy(text, describedAs: text)
    }

    private func openFolder() {
        guard let folder = row.folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
    }

    // MARK: Appearance

    private var symbolName: String {
        row.live?.symbolName ?? "terminal.fill"
    }

    private var tone: AccentTone {
        row.live?.tone ?? .gray
    }

    private var statusTone: AccentTone {
        switch row.status {
        case .running: .green
        case .starting, .stopping: .orange
        case .stopped: .gray
        case .failed: .red
        }
    }

    private var accessibilityDescription: String {
        let port = row.port.map { ", port \($0)" } ?? ""
        let state = switch row.status {
        case .running: "running"
        case .starting: "starting"
        case .stopping: "stopping"
        case .stopped: "stopped"
        case .failed(let message): "failed: \(message)"
        }
        return "\(row.name)\(port), \(state)"
    }
}
