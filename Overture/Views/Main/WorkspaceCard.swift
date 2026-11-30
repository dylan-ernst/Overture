import SwiftUI

/// One workspace: its header row, the services it runs, and a way to add another.
struct WorkspaceCard: View {
    let workspace: Workspace
    let runner: ServiceRunner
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
                onEdit: onEdit,
                onDelete: onDelete
            )

            if !workspace.services.isEmpty {
                Divider()
                    .padding(.horizontal, Theme.Spacing.small)
                    .padding(.vertical, Theme.Spacing.tight)

                ForEach(workspace.orderedServices) { service in
                    WorkspaceServiceRow(
                        service: service,
                        state: runner.state(of: service),
                        tone: workspace.tone,
                        onStart: { runner.start(service) },
                        onStop: { Task { await runner.stop(service.serviceID) } },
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
        .padding(Theme.Spacing.small)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .fill(Theme.Surface.card(colorScheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.Surface.cardStroke(colorScheme), lineWidth: 1)
        }
    }
}

private struct WorkspaceHeaderRow: View {
    let workspace: Workspace
    let runningCount: Int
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

            Spacer(minLength: Theme.Spacing.small)

            HStack(spacing: Theme.Spacing.tight) {
                RowIconButton(symbolName: "folder", help: "Open the project folder in Finder", action: openFolder)
                    .disabled(!folderExists)
                RowIconButton(symbolName: "pencil", help: "Edit workspace", action: onEdit)
                RowIconButton(symbolName: "trash", help: "Delete workspace", tone: .red, action: onDelete)
            }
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
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
        .onTapGesture(count: 2, perform: onEdit)
        .contextMenu {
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
        return runningCount == 0 ? count : "\(count), \(runningCount) running"
    }

    private func openFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: workspace.directoryPath)])
    }
}

/// One saved service: what it runs, where, and on which port. Never shows a secret value.
private struct WorkspaceServiceRow: View {
    let service: WorkspaceService
    let state: ServiceRunner.State?
    let tone: AccentTone
    let onStart: () -> Void
    let onStop: () -> Void
    let workspaceDirectory: String
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    private var isActive: Bool { state?.isActive ?? false }

    private var isStopping: Bool {
        if case .stopping = state { true } else { false }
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
                Button("Stop", action: onStop)
                    .disabled(isStopping)
            } else {
                Button("Start", action: onStart)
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
        case .running:
            RowIconButton(symbolName: "stop.fill", help: "Stop \(service.name) and everything it started", tone: .red, action: onStop)
        default:
            RowIconButton(symbolName: "play.fill", help: "Start \(service.name)", tone: .green, action: onStart)
        }
    }

    /// The command first, since that is what identifies a service, then where it runs when
    /// that is not the workspace folder, then how much environment it carries.
    private var subtitle: String {
        var parts = [service.command]
        if !service.workingDirectory.isEmpty {
            parts.append("in \(service.workingDirectory)")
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
