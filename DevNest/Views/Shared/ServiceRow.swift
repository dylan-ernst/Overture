import SwiftUI

/// One running service. Used by the dropdown and by the Ports screen, with the same
/// information in both places so the two never disagree.
struct ServiceRow: View {
    enum Style {
        /// Menu bar: name, port, one line of detail.
        case compact
        /// Main window: adds resource metrics.
        case full
    }

    let service: DevService
    let isConflicted: Bool
    var style: Style = .compact
    let actions: ServiceActions

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            ServiceIconTile(symbolName: service.symbolName, tone: service.tone)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Theme.Spacing.small) {
                    Text(service.displayName)
                        .font(Theme.Typography.rowTitle)
                        .lineLimit(1)

                    if isConflicted {
                        Label("conflict", systemImage: "exclamationmark.triangle.fill")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 10))
                            .foregroundStyle(Color(tone: .orange))
                            .help("More than one process is listening on port \(service.port).")
                    }
                }

                Text(subtitle)
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: Theme.Spacing.small)

            if style == .full {
                HStack(spacing: Theme.Spacing.medium) {
                    MetricLabel(symbolName: "cpu", value: Format.cpu(service.cpuPercent), help: "CPU usage")
                    MetricLabel(symbolName: "memorychip", value: Format.memory(service.residentMemoryBytes), help: "Memory")
                    MetricLabel(symbolName: "clock", value: Format.uptime(service.uptime), help: "Uptime")
                }
                .opacity(isHovering ? 0 : 1)
                .animation(Theme.Motion.standard, value: isHovering)
            }

            actionButtons
                .opacity(isHovering ? 1 : 0)
                .animation(Theme.Motion.standard, value: isHovering)
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, Theme.Spacing.small)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.06 : 0))
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
        .contextMenu { contextMenu }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(service.displayName) on port \(service.port)")
    }

    private var subtitle: String {
        var parts = ["Port \(service.port)", service.processName, "PID \(service.pid)"]
        if style == .full {
            parts.append(Format.addressList(service.addresses))
        }
        return parts.joined(separator: "  ·  ")
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: Theme.Spacing.tight) {
            if service.isWebReachable {
                RowIconButton(symbolName: "safari", help: "Open in browser") {
                    actions.openInBrowser(service)
                }
            }

            RowIconButton(symbolName: "doc.on.doc", help: "Copy localhost URL") {
                copyURL()
            }

            RowIconButton(symbolName: "stop.circle", help: "Stop this service", tone: .red) {
                Task { await actions.requestTermination(of: service) }
            }
        }
    }

    @ViewBuilder
    private var contextMenu: some View {
        if service.isWebReachable {
            Button("Open in Browser") { actions.openInBrowser(service) }
        }
        Button("Copy localhost URL") { copyURL() }
        Button("Copy Process Details") {
            actions.copy(processDetails, describedAs: "process details")
        }
        if service.process != nil {
            Button("Reveal Executable in Finder") { actions.revealInFinder(service) }
        }
        Divider()
        Button("Stop Service", role: .destructive) {
            Task { await actions.requestTermination(of: service) }
        }
    }

    private func copyURL() {
        let url = actions.url(for: service)?.absoluteString ?? "localhost:\(service.port)"
        actions.copy(url, describedAs: url)
    }

    private var processDetails: String {
        """
        \(service.displayName)
        Port: \(service.port) (\(service.networkProtocol.displayName))
        Addresses: \(Format.addressList(service.addresses))
        Process: \(service.processName)
        PID: \(service.pid)
        Command: \(service.process?.commandLine ?? "unavailable")
        """
    }
}

/// Small, quiet icon button used inside rows.
struct RowIconButton: View {
    let symbolName: String
    let help: String
    var tone: AccentTone = .blue
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovering ? Color(tone: tone) : Color.secondary)
                .frame(width: 22, height: 22)
                .background {
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .fill(Color(tone: tone).opacity(isHovering ? 0.14 : 0))
                }
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
    }
}
