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

                    // Naming the row after the project must not hide what is running,
                    // so the framework moves to a tag rather than disappearing.
                    if service.project != nil {
                        TechnologyTag(name: service.technologyName, tone: service.tone)
                    }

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

            // The metrics stay put on hover. They and the buttons are siblings here, and a
            // view at opacity 0 still occupies its space, so the buttons' room is reserved
            // either way: hiding the metrics frees nothing and only costs the reader the
            // numbers they hovered the row to act on.
            if style == .full {
                HStack(spacing: Theme.Spacing.medium) {
                    MetricLabel(symbolName: "cpu", value: Format.cpu(service.cpuPercent), help: "CPU usage")
                    MetricLabel(symbolName: "memorychip", value: Format.memory(service.residentMemoryBytes), help: "Memory")
                    MetricLabel(symbolName: "clock", value: Format.uptime(service.uptime), help: "Uptime")
                }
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
        .accessibilityLabel(accessibilityDescription)
    }

    private var accessibilityDescription: String {
        guard let project = service.project else {
            return "\(service.displayName) on port \(service.port)"
        }
        return "\(service.displayName), \(service.technologyName), on port \(service.port), at \(project.abbreviatedRoot)"
    }

    /// The project path is the most useful thing on the row once there is one, so it leads
    /// and the process identity follows. Without a project this is unchanged.
    private var subtitle: String {
        var parts = ["Port \(service.port)"]

        if let project = service.project {
            parts.append(project.abbreviatedRoot)
            if let subfolder = project.subfolderPath {
                parts.append("serving \(subfolder)")
            }
        } else {
            parts.append(service.processName)
        }

        parts.append("PID \(service.pid)")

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

            if service.project != nil {
                RowIconButton(symbolName: "folder", help: "Open project folder") {
                    actions.openProjectFolder(service)
                }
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
        if let project = service.project {
            Button("Open Project Folder") { actions.openProjectFolder(service) }
            Button("Copy Project Path") {
                actions.copy(project.root, describedAs: "project path")
            }
        }
        Button("Copy Process Details") {
            actions.copy(service.processDetails, describedAs: "process details")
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
}

/// Small, quiet icon button used inside rows.
struct RowIconButton: View {
    let symbolName: String
    let help: String
    var tone: AccentTone = .blue
    var glyphSize: CGFloat = 12
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(isHovering && isEnabled ? Color(tone: tone) : Color.secondary)
                .opacity(isEnabled ? 1 : 0.35)
                .frame(width: glyphSize + 12, height: glyphSize + 12)
                .background {
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .fill(Color(tone: tone).opacity(isHovering && isEnabled ? 0.14 : 0))
                }
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
    }
}

extension DevService {
    /// Everything worth pasting into a bug report or a chat, one fact per line.
    var processDetails: String {
        """
        \(displayName)
        Port: \(port) (\(networkProtocol.displayName))
        Project: \(project?.root ?? "not detected")
        Addresses: \(Format.addressList(addresses))
        Process: \(processName)
        PID: \(pid)
        Command: \(process?.commandLine ?? "unavailable")
        """
    }
}
