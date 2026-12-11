import SwiftUI

/// One workspace: its header row, then, when opened, the services it runs and a way to add
/// another. Clicking the header opens and closes it; its buttons never do.
struct WorkspaceCard: View {
    let workspace: Workspace
    let runner: ServiceRunner
    let lifecycle: WorkspaceLifecycle
    let health: HealthMonitor
    /// What each running service uses, keyed by `serviceID`, from the latest scan.
    let usage: [UUID: ResourceUsage]
    let isExpanded: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onAddService: () -> Void
    let onEditService: (WorkspaceService) -> Void
    let onDeleteService: (WorkspaceService) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            WorkspaceHeaderRow(
                workspace: workspace,
                runningCount: workspace.services.filter(runner.isActive).count,
                usage: ResourceUsage.total(of: workspace.services.map(\.serviceID), in: usage),
                // Running only: a status outlives its service until the monitor's next tick.
                unhealthyCount: workspace.services.filter { runner.isActive($0) && health.status(of: $0)?.isHealthy == false }.count,
                isBusy: lifecycle.isBusy(workspace),
                isExpanded: isExpanded,
                onToggle: onToggle,
                onStartAll: { Task { await lifecycle.startWorkspace(workspace) } },
                onStopAll: { Task { await lifecycle.stopWorkspace(workspace) } },
                onRestartAll: { Task { await lifecycle.restartWorkspace(workspace) } },
                onEdit: onEdit,
                onDelete: onDelete
            )

            // A Layout rather than an `if`, so the services are uncovered on the same curve the
            // card grows by instead of appearing at full height on the first frame.
            RevealLayout(fraction: isExpanded ? 1 : 0) {
                serviceList
            }
            .clipped()
            .opacity(isExpanded ? 1 : 0)
            .allowsHitTesting(isExpanded)
            .accessibilityHidden(!isExpanded)
        }
        .padding(Theme.Spacing.small)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .fill(Theme.Surface.card(colorScheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.Surface.cardStroke(colorScheme), lineWidth: 1)
        }
        // Declared here as well as wrapped around the toggle, so a change that arrives from
        // UserDefaults rather than a click still animates instead of snapping.
        .animation(Theme.Motion.standard, value: isExpanded)
    }

    private var serviceList: some View {
        VStack(alignment: .leading, spacing: 2) {
            Divider()
                .padding(.horizontal, Theme.Spacing.small)
                .padding(.vertical, Theme.Spacing.tight)

            if !workspace.services.isEmpty {
                ForEach(workspace.orderedServices) { service in
                    WorkspaceServiceRow(
                        service: service,
                        state: runner.state(of: service),
                        health: health.status(of: service),
                        usage: usage[service.serviceID],
                        tone: workspace.tone,
                        dependencyNames: dependencyNames(of: service),
                        isLocked: lifecycle.isBusy(workspace),
                        onStart: { Task { await lifecycle.start(service) } },
                        onStop: { Task { await runner.stop(service.serviceID) } },
                        onRestart: { Task { await lifecycle.restart(service) } },
                        workspaceDirectory: workspace.directoryPath,
                        onEdit: { onEditService(service) },
                        onDelete: { onDeleteService(service) }
                    )
                }
            }

            Button(action: onAddService) {
                Label(workspace.services.isEmpty ? "Add the first service" : "Add Service", systemImage: "plus")
                    .font(Theme.Typography.rowSubtitle)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, Theme.Spacing.small)
            .padding(.vertical, Theme.Spacing.tight)
            .help("Add a command this workspace runs, such as its dev server")
        }
    }

    /// Names of what this service waits for, in the workspace's order.
    private func dependencyNames(of service: WorkspaceService) -> [String] {
        workspace.orderedServices
            .filter { service.dependencyIDs.contains($0.serviceID) }
            .map(\.name)
    }
}

private struct WorkspaceHeaderRow: View {
    let workspace: Workspace
    let runningCount: Int
    /// Everything the workspace's running services use together, or nil when none is measured.
    let usage: ResourceUsage?
    let unhealthyCount: Int
    let isBusy: Bool
    let isExpanded: Bool
    let onToggle: () -> Void
    let onStartAll: () -> Void
    let onStopAll: () -> Void
    let onRestartAll: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    /// Checked on every draw rather than stored, because the folder can be moved or deleted
    /// in Finder at any time. One `stat` per row is cheap.
    private var folderExists: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: workspace.directoryPath, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            disclosure

            Spacer(minLength: Theme.Spacing.small)

            if runningCount > 0, let usage {
                ResourceMetrics(usage: usage, subject: "\(workspace.name)'s running services")
            }

            HStack(spacing: Theme.Spacing.tight) {
                RowIconButton(symbolName: "folder", help: "Open the project folder in Finder", action: openFolder)
                    .disabled(!folderExists)
                RowIconButton(symbolName: "pencil", help: "Edit workspace", action: onEdit)
                RowIconButton(symbolName: "trash", help: "Delete workspace", tone: .red, action: onDelete)
            }
            .opacity(isHovering ? 1 : 0)
            .animation(Theme.Motion.standard, value: isHovering)

            // Always visible, like a service row's run button: it is the card's main action.
            workspaceControls

            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                .frame(width: 14, height: 14)
                .help(isExpanded ? "Hide services" : "Show services")
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, Theme.Spacing.small)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.06 : 0))
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
        .onTapGesture(perform: onToggle)
        .contextMenu {
            Button(isExpanded ? "Hide Services" : "Show Services", action: onToggle)
            Divider()
            if !workspace.services.isEmpty {
                Button("Start All", action: onStartAll)
                    .disabled(isBusy)
                if runningCount > 0 {
                    Button("Restart All", action: onRestartAll)
                        .disabled(isBusy)
                    Button("Stop All", action: onStopAll)
                        .disabled(isBusy)
                }
                Divider()
            }
            Button("Edit Workspace", action: onEdit)
            Button("Open Project Folder", action: openFolder)
                .disabled(!folderExists)
            Button("Copy Project Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(workspace.directoryPath, forType: .string)
            }
            Divider()
            Button("Delete Workspace", role: .destructive, action: onDelete)
        }
    }

    /// The icon and the name as one accessibility element that opens and closes the card. The
    /// buttons stay outside it, so VoiceOver can still reach each of them on its own.
    private var disclosure: some View {
        HStack(spacing: Theme.Spacing.medium) {
            WorkspaceIconTile(
                symbolName: workspace.symbolName,
                faviconURL: workspace.shownFaviconURL,
                tone: workspace.tone,
                size: 32
            )

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Theme.Spacing.small) {
                    Text(workspace.name)
                        .font(Theme.Typography.rowTitle)
                        .lineLimit(1)

                    if !folderExists {
                        TechnologyTag(name: "Folder not found", tone: .orange)
                            .help("Nothing is at \(abbreviatedPath) any more. Edit the workspace to choose where it moved.")
                    }
                }

                Text("\(abbreviatedPath)  ·  \(serviceSummary)")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityAction(named: isExpanded ? "Hide services" : "Show services", onToggle)
    }

    /// Start all when nothing is running; restart and stop all once anything is. A spinner
    /// while a start or stop is working through the workspace in order.
    @ViewBuilder
    private var workspaceControls: some View {
        if isBusy {
            ProgressView()
                .controlSize(.small)
                .frame(width: 22, height: 22)
                .help("Working through \(workspace.name) in dependency order")
        } else if runningCount > 0 {
            HStack(spacing: Theme.Spacing.tight) {
                RowIconButton(symbolName: "arrow.clockwise", help: "Restart every service in \(workspace.name), in dependency order", action: onRestartAll)
                RowIconButton(symbolName: "stop.fill", help: "Stop every service in \(workspace.name), each after what needs it", tone: .red, action: onStopAll)
            }
        } else if !workspace.services.isEmpty {
            RowIconButton(symbolName: "play.fill", help: "Start every service in \(workspace.name), each after what it needs", tone: .green, action: onStartAll)
        }
    }

    private var abbreviatedPath: String {
        (workspace.directoryPath as NSString).abbreviatingWithTildeInPath
    }

    private var serviceSummary: String {
        let count: String
        switch workspace.services.count {
        case 0: return "No services yet"
        case 1: count = "1 service"
        default: count = "\(workspace.services.count) services"
        }
        guard runningCount > 0 else { return count }
        let unhealthy = unhealthyCount > 0 ? ", \(unhealthyCount) unhealthy" : ""
        return "\(count), \(runningCount) running\(unhealthy)"
    }

    private func openFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: workspace.directoryPath)])
    }
}

/// One saved service: what it runs, where, and on which port. Never shows a secret value.
private struct WorkspaceServiceRow: View {
    let service: WorkspaceService
    let state: ServiceRunner.State?
    /// The last health check while it runs, nil before the first or when it has none.
    let health: HealthStatus?
    let usage: ResourceUsage?
    let tone: AccentTone
    let dependencyNames: [String]
    /// A whole-workspace start or stop is running, so single controls wait for it.
    let isLocked: Bool
    let onStart: () -> Void
    let onStop: () -> Void
    let onRestart: () -> Void
    let workspaceDirectory: String
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    private var isActive: Bool { state?.isActive ?? false }

    private var isStopping: Bool {
        if case .stopping = state { true } else { false }
    }

    private var isWaiting: Bool {
        if case .waiting = state { true } else { false }
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            ServiceIconTile(symbolName: "terminal.fill", tone: tone)
                .padding(.leading, Theme.Spacing.tight)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Theme.Spacing.small) {
                    Text(service.name)
                        .font(Theme.Typography.rowTitle)
                        .lineLimit(1)

                    if let port = service.expectedPort {
                        TechnologyTag(name: ":\(port)", tone: tone)
                    }

                    if isActive, let health {
                        HealthTag(status: health, check: HealthCheck(service: service))
                    }
                }

                Text(subtitle)
                    .font(Theme.Typography.metric)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(service.command)

                if let state {
                    ServiceRunStatus(state: state)
                }
            }

            Spacer(minLength: Theme.Spacing.small)

            if isActive, let usage {
                ResourceMetrics(usage: usage, subject: service.name)
            }

            HStack(spacing: Theme.Spacing.tight) {
                RowIconButton(symbolName: "pencil", help: "Edit service", action: onEdit)
                RowIconButton(symbolName: "trash", help: "Remove service", tone: .red, action: onDelete)
            }
            .opacity(isHovering ? 1 : 0)
            .animation(Theme.Motion.standard, value: isHovering)

            // Always visible, unlike the edit controls, because it is the row's main action.
            runButton
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, Theme.Spacing.tight + 2)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.06 : 0))
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
        .onTapGesture(count: 2, perform: onEdit)
        .contextMenu {
            if isActive {
                Button("Restart", action: onRestart)
                    .disabled(isStopping || isLocked)
                Button("Stop", action: onStop)
                    .disabled(isStopping || isLocked)
            } else {
                Button("Start", action: onStart)
                    .disabled(isWaiting || isLocked)
            }
            Divider()
            Button("Edit Service", action: onEdit)
            Button("Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(service.command, forType: .string)
            }
            Divider()
            Button("Remove Service", role: .destructive, action: onDelete)
        }
    }

    @ViewBuilder
    private var runButton: some View {
        switch state {
        case .stopping:
            ProgressView()
                .controlSize(.small)
                .frame(width: 22, height: 22)
                .help("Stopping \(service.name)")
        case .waiting:
            ProgressView()
                .controlSize(.small)
                .frame(width: 22, height: 22)
                .help("\(service.name) starts once what it needs is ready")
        case .running:
            RowIconButton(symbolName: "stop.fill", help: "Stop \(service.name) and everything it started", tone: .red, action: onStop)
                .disabled(isLocked)
        default:
            RowIconButton(symbolName: "play.fill", help: startHelp, tone: .green, action: onStart)
                .disabled(isLocked)
        }
    }

    private var startHelp: String {
        guard !dependencyNames.isEmpty else { return "Start \(service.name)" }
        return "Start \(service.name), after \(dependencyNames.formatted(.list(type: .and))) if not already up"
    }

    /// The command first, since that is what identifies a service, then where it runs when
    /// that is not the workspace folder, what it waits for, then how much environment it carries.
    private var subtitle: String {
        var parts = [service.command]
        if !service.workingDirectory.isEmpty {
            parts.append("in \(service.workingDirectory)")
        }
        if !dependencyNames.isEmpty {
            parts.append("after \(dependencyNames.formatted(.list(type: .and)))")
        }

        let plain = service.environmentValues.count
        let secret = service.secretEnvironmentKeys.count
        if plain + secret > 0 {
            let total = plain + secret
            var env = "\(total) \(total == 1 ? "variable" : "variables")"
            if secret > 0 { env += ", \(secret) secret" }
            parts.append(env)
        }
        return parts.joined(separator: "  ·  ")
    }
}

/// CPU and memory for a running service or a whole workspace, its child processes included.
private struct ResourceMetrics: View {
    let usage: ResourceUsage
    let subject: String

    private var help: String {
        let processes = usage.processCount == 1 ? "1 process" : "\(usage.processCount) processes"
        return "What \(subject) use\(subject.hasSuffix("services") ? "" : "s") across \(processes), from the last scan"
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            MetricLabel(symbolName: "cpu", value: Format.cpu(usage.cpuPercent), help: help)
            MetricLabel(symbolName: "memorychip", value: Format.memory(usage.memoryBytes), help: help)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("CPU \(Format.cpu(usage.cpuPercent)), memory \(Format.memory(usage.memoryBytes))")
    }
}

/// Healthy or Unhealthy beside a running service's name, with what the check found on hover.
private struct HealthTag: View {
    let status: HealthStatus
    let check: HealthCheck?

    var body: some View {
        TechnologyTag(name: status.isHealthy ? "Healthy" : "Unhealthy", tone: status.isHealthy ? .green : .red)
            .help(help)
    }

    private var help: String {
        let what = check.map { "Checked \($0.summary) every few seconds. " } ?? ""
        return "\(what)Last answer: \(status.detail)"
    }
}
