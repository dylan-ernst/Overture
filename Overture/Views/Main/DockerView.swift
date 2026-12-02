import AppKit
import SwiftUI

/// Docker's containers: whether Docker is there and running, every container with its
/// image, status, published ports, CPU and memory, grouped by Compose project, with start,
/// stop, restart and logs for each container and up, stop, restart and down for each project.
struct DockerView: View {
    let environment: AppEnvironment
    let chrome: SectionChrome

    @State private var logsFor: DockerContainer?
    /// The project waiting on the Down confirmation.
    @State private var downCandidate: DockerComposeProject?

    /// Owned by the environment and polled by the main window, so the list is already
    /// filled in when this screen opens.
    private var viewModel: DockerViewModel { environment.dockerModel }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
        }
        .sheet(item: $logsFor) { container in
            DockerLogsSheet(container: container, client: environment.docker)
        }
        .confirmationDialog(
            "Take down \(downCandidate?.name ?? "")?",
            isPresented: Binding(get: { downCandidate != nil }, set: { if !$0 { downCandidate = nil } }),
            presenting: downCandidate
        ) { project in
            Button("Take Down", role: .destructive) {
                Task { await viewModel.perform(.down, on: project) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { project in
            Text("Removes the \(project.containers.count) \(project.containers.count == 1 ? "container" : "containers") and the networks of \(project.name). Volumes, and the data in them, are kept. Up brings it back.")
        }
        // Only this screen draws CPU and memory, so only it asks for them.
        .onAppear { viewModel.wantsStats = true }
        .onDisappear { viewModel.wantsStats = false }
    }

    // MARK: Header

    private var header: some View {
        @Bindable var viewModel = viewModel
        return SectionHeader(section: .docker, subtitle: subtitle, chrome: headerChrome) {
            if viewModel.status?.isRunning == true {
                SearchField(placeholder: "Search containers, images, ports", text: $viewModel.query)
                    .frame(minWidth: 120, maxWidth: 240)
            }
        }
    }

    /// The window's refresh rescans ports; here it checks Docker again too.
    private var headerChrome: SectionChrome {
        SectionChrome(
            isSidebarShown: chrome.isSidebarShown,
            isRefreshing: chrome.isRefreshing || viewModel.isRefreshing,
            toggleSidebar: chrome.toggleSidebar,
            refresh: {
                chrome.refresh()
                Task { await viewModel.refresh() }
            }
        )
    }

    private var subtitle: String {
        guard case .running(let version) = viewModel.status else { return MainSection.docker.subtitle }
        let running = viewModel.count(for: .running)
        let total = viewModel.containers.count
        return "Engine \(version) · \(running) of \(total) \(total == 1 ? "container" : "containers") running"
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch viewModel.status {
        case nil:
            ProgressView("Checking for Docker…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notInstalled:
            EmptyStateView(
                symbolName: "shippingbox",
                title: "Docker is not installed",
                message: "Overture looks for the docker command where Docker Desktop, Homebrew, OrbStack and Rancher Desktop put it, and found none."
            )
        case .notRunning(let desktopAppURL):
            EmptyStateView(
                symbolName: "powersleep",
                title: "Docker is not running",
                message: "Start Docker and this screen fills in on its own within a few seconds.",
                actionTitle: desktopAppURL == nil ? nil : "Open Docker Desktop",
                action: desktopAppURL.map { url in { openDockerDesktop(at: url) } }
            )
        case .unavailable(let message):
            EmptyStateView(
                symbolName: "exclamationmark.triangle",
                title: "Docker did not answer",
                message: message,
                actionTitle: "Try again"
            ) {
                Task { await viewModel.refresh() }
            }
        case .running:
            VStack(spacing: 0) {
                filterRow
                containerList
            }
        }
    }

    private var filterRow: some View {
        @Bindable var viewModel = viewModel
        return HStack(spacing: Theme.Spacing.medium) {
            Picker("Show", selection: $viewModel.filter) {
                ForEach(DockerFilter.allCases) { filter in
                    Text("\(filter.title) \(viewModel.count(for: filter))").tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            if let listError = viewModel.listError {
                Label("Could not refresh the list: \(listError)", systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(Color(tone: .orange))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(listError)
            } else if let statsError = viewModel.statsError {
                Label("CPU and memory could not be read: \(statsError)", systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(Color(tone: .orange))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(statsError)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Overview.pagePadding)
        .padding(.bottom, Theme.Spacing.medium)
    }

    @ViewBuilder
    private var containerList: some View {
        let containers = viewModel.visibleContainers

        Group {
            if containers.isEmpty {
                if viewModel.isEmptyBecauseOfFilter {
                    EmptyStateView(
                        symbolName: "magnifyingglass",
                        title: "No match",
                        message: "No container under \(viewModel.filter.title) matches that search."
                    )
                } else {
                    EmptyStateView(
                        symbolName: "shippingbox",
                        title: "No containers",
                        message: "Containers made with docker run or Compose appear here, running or stopped."
                    )
                }
            } else {
                let groups = viewModel.visibleGroups
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups.projects) { visible in
                            // Actions and counts use the whole project; the rows only what
                            // the filter shows.
                            let project = viewModel.fullProject(named: visible.name) ?? visible
                            DockerProjectHeader(
                                project: project,
                                pending: viewModel.composePending[project.name],
                                error: viewModel.composeErrors[project.name],
                                perform: { action in
                                    if action == .down {
                                        downCandidate = project
                                    } else {
                                        Task { await viewModel.perform(action, on: project) }
                                    }
                                },
                                revealFolder: revealInFinder
                            )
                            rows(visible.containers, inProject: true)
                        }

                        if !groups.standalone.isEmpty {
                            if !groups.projects.isEmpty {
                                DockerGroupCaption(title: "Standalone containers")
                            }
                            rows(groups.standalone, inProject: false)
                        }
                    }
                    .padding(Theme.Docker.listInset)
                }
                // House rule: no native scrollbar anywhere in the app.
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardSurface(cornerRadius: Theme.Docker.cardRadius)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Docker.cardRadius, style: .continuous))
        .padding(.horizontal, Theme.Overview.pagePadding)
        .padding(.bottom, Theme.Overview.pagePadding)
    }

    private func rows(_ containers: [DockerContainer], inProject: Bool) -> some View {
        ForEach(Array(containers.enumerated()), id: \.element.id) { index, container in
            DockerContainerRow(
                container: container,
                inProject: inProject,
                stats: viewModel.stats[container.id],
                cpuHistory: viewModel.cpuHistory[container.id] ?? [],
                pending: viewModel.pending[container.id],
                error: viewModel.actionErrors[container.id],
                showsSeparator: index < containers.count - 1,
                perform: { action in
                    Task { await viewModel.perform(action, on: container) }
                },
                openPort: openInBrowser,
                showLogs: { logsFor = container }
            )
            .padding(.leading, inProject ? Theme.Docker.projectIndent : 0)
            .contextMenu { rowMenu(container) }
        }
    }

    @ViewBuilder
    private func rowMenu(_ container: DockerContainer) -> some View {
        Button("Show Logs") { logsFor = container }
        Divider()
        Button("Copy Container ID") { copyToPasteboard(container.id) }
        Button("Copy Name") { copyToPasteboard(container.name) }
        Button("Copy Image") { copyToPasteboard(container.image) }
    }

    // MARK: AppKit

    private func openDockerDesktop(at url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            Task { @MainActor in
                environment.activity.record(.failure, "Docker Desktop could not be opened: \(error.localizedDescription)", about: .system)
            }
        }
    }

    private func openInBrowser(_ port: Int) {
        let scheme = environment.settings.openUsingHTTPS ? "https" : "http"
        guard let url = URL(string: "\(scheme)://localhost:\(port)") else { return }
        NSWorkspace.shared.open(url)
    }

    private func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

// MARK: - Row

private struct DockerContainerRow: View {
    let container: DockerContainer
    /// Inside a project group, which already names the project, the tag shows the service only.
    let inProject: Bool
    let stats: DockerStats?
    let cpuHistory: [Double]
    let pending: DockerContainerAction?
    let error: String?
    let showsSeparator: Bool
    let perform: (DockerContainerAction) -> Void
    let openPort: (Int) -> Void
    let showLogs: () -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            HStack(spacing: Theme.Spacing.medium) {
                StatusDot(tone: container.state.tone, isActive: container.state.isUp)
                    .help(container.state.title)

                identity
                    .frame(maxWidth: .infinity, alignment: .leading)

                ports
                    .frame(width: Theme.Docker.portColumn, alignment: .leading)

                cpu
                    .frame(width: Theme.Docker.cpuColumn, alignment: .leading)

                memory
                    .frame(width: Theme.Docker.memoryColumn, alignment: .leading)

                actions
                    .frame(width: Theme.Docker.actionColumn, alignment: .trailing)
            }

            if let error {
                Label(error, systemImage: "xmark.octagon.fill")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(Color(tone: .red))
                    .lineLimit(2)
                    .padding(.leading, Theme.Size.statusDot + Theme.Spacing.medium)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, Theme.Docker.rowHorizontalPadding)
        .padding(.vertical, Theme.Spacing.small + 2)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.04 : 0))
        }
        .overlay(alignment: .bottom) {
            if showsSeparator {
                Divider().padding(.horizontal, Theme.Docker.rowHorizontalPadding)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Theme.Spacing.small) {
                Text(container.name)
                    .font(Theme.Typography.rowTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let project = container.composeProject {
                    Text(inProject ? (container.composeService ?? project) : container.composeService.map { "\(project) / \($0)" } ?? project)
                        .font(Theme.Typography.tag)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .lineLimit(1)
                        .help("Compose project \(project)")
                }
            }

            Text("\(container.image) · \(container.statusText)")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help("\(container.image)\n\(container.statusText)\nID \(container.shortID)")
        }
    }

    @ViewBuilder
    private var ports: some View {
        let published = container.publishedPorts
        if published.isEmpty {
            Text("No ports")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.tertiary)
        } else {
            HStack(spacing: Theme.Spacing.tight) {
                ForEach(published.prefix(Theme.Docker.maximumPortPills), id: \.self) { port in
                    DockerPortPill(port: port, isUp: container.state.isUp) { openPort(port) }
                }
                if published.count > Theme.Docker.maximumPortPills {
                    Text("+\(published.count - Theme.Docker.maximumPortPills)")
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(.secondary)
                        .help(published.dropFirst(Theme.Docker.maximumPortPills).map { ":\($0)" }.joined(separator: ", "))
                }
            }
        }
    }

    /// Blank for a stopped container, which uses nothing; an ellipsis while the first
    /// reading is on its way.
    @ViewBuilder
    private var cpu: some View {
        if let stats {
            HStack(spacing: Theme.Spacing.small) {
                Text(Format.cpu(stats.cpuPercent))
                    .font(Theme.Typography.metric)
                    .frame(width: Theme.Overview.cpuValueWidth, alignment: .leading)
                Sparkline(values: cpuHistory)
                    .frame(width: Theme.Overview.sparklineWidth, height: Theme.Overview.sparklineHeight)
            }
            .help("CPU \(Format.cpu(stats.cpuPercent)) of one core")
        } else if container.state.isUp {
            Text("…").font(Theme.Typography.metric).foregroundStyle(.tertiary)
        } else {
            ColumnSpacer()
        }
    }

    @ViewBuilder
    private var memory: some View {
        if let stats {
            Text(Format.memory(stats.memoryBytes))
                .font(Theme.Typography.metric)
                .lineLimit(1)
                .help("\(Format.memory(stats.memoryBytes)) of a \(Format.memory(stats.memoryLimitBytes)) limit")
        } else if container.state.isUp {
            Text("…").font(Theme.Typography.metric).foregroundStyle(.tertiary)
        } else {
            ColumnSpacer()
        }
    }

    @ViewBuilder
    private var actions: some View {
        if let pending {
            HStack(spacing: Theme.Spacing.tight) {
                ProgressView().controlSize(.small)
                Text(Self.progressTitle(pending))
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: Theme.Spacing.hairline) {
                if container.state.isUp {
                    RowIconButton(symbolName: "stop.fill", help: "Stop \(container.name)", tone: .red) { perform(.stop) }
                } else {
                    RowIconButton(symbolName: "play.fill", help: "Start \(container.name)", tone: .green) { perform(.start) }
                }
                RowIconButton(symbolName: "arrow.clockwise", help: "Restart \(container.name)") { perform(.restart) }
                RowIconButton(symbolName: "text.alignleft", help: "Show the logs of \(container.name)", action: showLogs)
            }
        }
    }

    private static func progressTitle(_ action: DockerContainerAction) -> String {
        switch action {
        case .start: "Starting"
        case .stop: "Stopping"
        case .restart: "Restarting"
        }
    }
}

/// Holds a fixed column open when it has nothing to show. An empty `@ViewBuilder` branch
/// is an `EmptyView`, which ignores `.frame(width:)`, so the column collapsed and pulled the
/// row's other columns out of line.
private struct ColumnSpacer: View {
    var body: some View {
        Color.clear.frame(height: 1).accessibilityHidden(true)
    }
}

private struct DockerPortPill: View {
    let port: Int
    let isUp: Bool
    let open: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let color = Theme.Surface.portPill(colorScheme)
        Button(action: open) {
            Text(verbatim: ":\(port)")
                .font(Theme.Typography.portPill)
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(color.opacity(isUp ? 0.18 : 0.10)))
                .opacity(isUp ? 1 : 0.7)
        }
        .buttonStyle(.plain)
        .disabled(!isUp)
        .help(isUp ? "Open localhost:\(port) in the browser" : "Port \(port), published when the container runs")
    }
}

// MARK: - Compose project

private struct DockerProjectHeader: View {
    let project: DockerComposeProject
    let pending: DockerComposeAction?
    let error: String?
    let perform: (DockerComposeAction) -> Void
    let revealFolder: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            HStack(spacing: Theme.Spacing.medium) {
                ServiceIconTile(symbolName: "square.stack.3d.up", tone: .blue, size: Theme.Docker.projectIcon)

                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .font(Theme.Typography.groupTitle)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(project.workingDirectory ?? "")
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                actions
            }

            if let error {
                Label(error, systemImage: "xmark.octagon.fill")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(Color(tone: .red))
                    .lineLimit(3)
                    .padding(.leading, Theme.Docker.projectIcon + Theme.Spacing.medium)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, Theme.Docker.rowHorizontalPadding)
        .padding(.top, Theme.Spacing.medium)
        .padding(.bottom, Theme.Spacing.tight)
        .contextMenu {
            if let folder = project.workingDirectory {
                Button("Show Project Folder in Finder") { revealFolder(folder) }
            }
        }
    }

    private var subtitle: String {
        let total = project.containers.count
        let counts = "\(project.runningCount) of \(total) \(total == 1 ? "service" : "services") running"
        guard let folder = project.workingDirectory else { return counts }
        return "\(counts) · \((folder as NSString).abbreviatingWithTildeInPath)"
    }

    @ViewBuilder
    private var actions: some View {
        if let pending {
            HStack(spacing: Theme.Spacing.tight) {
                ProgressView().controlSize(.small)
                Text(pending.progressTitle)
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
            }
        } else {
            let allUp = project.runningCount == project.containers.count
            HStack(spacing: Theme.Spacing.hairline) {
                RowIconButton(
                    symbolName: "play.fill",
                    help: allUp ? "Every service of \(project.name) is running" : "Bring up \(project.name) (docker compose up)",
                    tone: .green
                ) { perform(.up) }
                .disabled(allUp)
                RowIconButton(symbolName: "stop.fill", help: "Stop every service of \(project.name)", tone: .red) { perform(.stop) }
                    .disabled(project.runningCount == 0)
                RowIconButton(symbolName: "arrow.clockwise", help: "Restart every service of \(project.name)") { perform(.restart) }
                    .disabled(project.runningCount == 0)
                RowIconButton(symbolName: "trash", help: "Take down \(project.name): remove its containers and networks, keep volumes", tone: .red) {
                    perform(.down)
                }
            }
            .frame(width: Theme.Docker.actionColumn + Theme.Docker.actionColumn / 3, alignment: .trailing)
        }
    }
}

private struct DockerGroupCaption: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(Theme.Typography.sectionTitle)
            .kerning(0.6)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Docker.rowHorizontalPadding)
            .padding(.top, Theme.Spacing.large)
            .padding(.bottom, Theme.Spacing.tight)
    }
}
