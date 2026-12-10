import AppKit
import SwiftUI

/// Homebrew's services: whether Homebrew is installed, every service on each install with
/// its state, pid and listening ports, and start, stop, restart and its log for each one.
struct HomebrewView: View {
    let environment: AppEnvironment
    let chrome: SectionChrome

    /// Owned by the environment and polled by the main window, so the list is already
    /// filled in when this screen opens.
    private var viewModel: HomebrewViewModel { environment.homebrewModel }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
        }
    }

    // MARK: Header

    private var header: some View {
        @Bindable var viewModel = viewModel
        return SectionHeader(section: .homebrew, subtitle: subtitle, chrome: headerChrome) {
            if !viewModel.services.isEmpty {
                SearchField(placeholder: "Search services, commands", text: $viewModel.query)
                    .frame(minWidth: 120, maxWidth: 240)
            }
        }
    }

    /// The window's refresh rescans ports; here it checks Homebrew again too.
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
        guard let listing = viewModel.listing, !listing.installations.isEmpty, !listing.allFailed else {
            return MainSection.homebrew.subtitle
        }
        let total = listing.services.count
        return "\(viewModel.count(for: .running)) of \(total) \(total == 1 ? "service" : "services") running"
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if let listing = viewModel.listing {
            if listing.installations.isEmpty {
                EmptyStateView(
                    symbolName: "mug",
                    title: "Homebrew is not installed",
                    message: "Overture looks for brew in /opt/homebrew and /usr/local, where Homebrew installs itself, and found neither."
                )
            } else if listing.allFailed && listing.services.isEmpty {
                EmptyStateView(
                    symbolName: "exclamationmark.triangle",
                    title: "Homebrew did not answer",
                    message: listing.failures.values.sorted().joined(separator: "\n"),
                    actionTitle: "Try again"
                ) {
                    Task { await viewModel.refresh() }
                }
            } else {
                VStack(spacing: 0) {
                    filterRow(listing)
                    serviceList(listing)
                }
            }
        } else {
            ProgressView("Checking for Homebrew…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func filterRow(_ listing: HomebrewListing) -> some View {
        @Bindable var viewModel = viewModel
        return HStack(spacing: Theme.Spacing.medium) {
            Picker("Show", selection: $viewModel.filter) {
                ForEach(HomebrewFilter.allCases) { filter in
                    Text("\(filter.title) \(viewModel.count(for: filter))").tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            // One install failing must not read as "no services" for it.
            if let failure = listing.failures.sorted(by: { $0.key < $1.key }).first {
                Label("brew at \(failure.key) did not answer: \(failure.value)", systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(Color(tone: .orange))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(failure.value)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Overview.pagePadding)
        .padding(.bottom, Theme.Spacing.medium)
    }

    @ViewBuilder
    private func serviceList(_ listing: HomebrewListing) -> some View {
        let services = viewModel.visibleServices
        // Captions only earn their place when two installs share the list.
        let showsInstallCaptions = listing.installations.count > 1

        Group {
            if services.isEmpty {
                if viewModel.isEmptyBecauseOfFilter {
                    EmptyStateView(
                        symbolName: "magnifyingglass",
                        title: "No match",
                        message: "No service under \(viewModel.filter.title) matches that search."
                    )
                } else {
                    EmptyStateView(
                        symbolName: "mug",
                        title: "No Homebrew services",
                        message: "Formulae that ship a service, such as postgresql or redis, appear here once installed, running or stopped."
                    )
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(listing.installations) { installation in
                            let inInstall = services.filter { $0.prefix == installation.prefix }
                            if !inInstall.isEmpty {
                                if showsInstallCaptions {
                                    HomebrewGroupCaption(title: installation.title)
                                }
                                rows(inInstall)
                            }
                        }
                    }
                    .padding(Theme.Homebrew.listInset)
                }
                // House rule: no native scrollbar anywhere in the app.
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardSurface(cornerRadius: Theme.Homebrew.cardRadius)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Homebrew.cardRadius, style: .continuous))
        .padding(.horizontal, Theme.Overview.pagePadding)
        .padding(.bottom, Theme.Overview.pagePadding)
    }

    private func rows(_ services: [HomebrewService]) -> some View {
        ForEach(Array(services.enumerated()), id: \.element.id) { index, service in
            HomebrewServiceRow(
                service: service,
                ports: ports(of: service),
                pending: viewModel.pending[service.id],
                error: viewModel.actionErrors[service.id],
                hasLog: logURL(of: service) != nil,
                showsSeparator: index < services.count - 1,
                perform: { action in
                    Task {
                        await viewModel.perform(action, on: service)
                        // So Ports and the Overview show the port opening or closing now.
                        await environment.coordinator.refresh()
                    }
                },
                openPort: openInBrowser,
                openLog: { openLog(of: service) }
            )
            .contextMenu { rowMenu(service) }
        }
    }

    /// The ports the service's process listens on, from the latest scan, so a running
    /// database shows :5432 without Overture asking anything of its own.
    private func ports(of service: HomebrewService) -> [Int] {
        guard service.isUp, let pid = service.pid else { return [] }
        let found = environment.coordinator.snapshot.services
            .filter { $0.pid == pid }
            .map(\.port)
        return Array(Set(found)).sorted()
    }

    @ViewBuilder
    private func rowMenu(_ service: HomebrewService) -> some View {
        if logURL(of: service) != nil {
            Button("Open Log") { openLog(of: service) }
        }
        if let plist = service.plistPath, FileManager.default.fileExists(atPath: plist) {
            Button("Show Service File in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: plist)])
            }
        }
        Divider()
        Button("Copy Name") { copyToPasteboard(service.name) }
        if let command = service.command {
            Button("Copy Command") { copyToPasteboard(command) }
        }
    }

    // MARK: AppKit

    private func logURL(of service: HomebrewService) -> URL? {
        guard let path = service.preferredLogPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// Opens in whatever reads `.log` files, Console by default.
    private func openLog(of service: HomebrewService) {
        guard let url = logURL(of: service) else { return }
        if !NSWorkspace.shared.open(url) {
            environment.activity.record(.failure, "The log of \(service.name) could not be opened.", about: HomebrewViewModel.subject(for: service))
        }
    }

    private func openInBrowser(_ port: Int) {
        let scheme = environment.settings.openUsingHTTPS ? "https" : "http"
        guard let url = URL(string: "\(scheme)://localhost:\(port)") else { return }
        NSWorkspace.shared.open(url)
    }

    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

// MARK: - Row

private struct HomebrewServiceRow: View {
    let service: HomebrewService
    let ports: [Int]
    let pending: HomebrewServiceAction?
    let error: String?
    let hasLog: Bool
    let showsSeparator: Bool
    let perform: (HomebrewServiceAction) -> Void
    let openPort: (Int) -> Void
    let openLog: () -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            HStack(spacing: Theme.Spacing.medium) {
                StatusDot(tone: service.tone, isActive: service.isUp)
                    .help(service.statusTitle)

                identity
                    .frame(maxWidth: .infinity, alignment: .leading)

                portPills
                    .frame(width: Theme.Homebrew.portColumn, alignment: .leading)

                actions
                    .frame(width: Theme.Homebrew.actionColumn, alignment: .trailing)
            }

            if let error {
                Label(error, systemImage: "xmark.octagon.fill")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(Color(tone: .red))
                    .lineLimit(3)
                    .padding(.leading, Theme.Size.statusDot + Theme.Spacing.medium)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, Theme.Homebrew.rowHorizontalPadding)
        .padding(.vertical, Theme.Spacing.small + 2)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.04 : 0))
        }
        .overlay(alignment: .bottom) {
            if showsSeparator {
                Divider().padding(.horizontal, Theme.Homebrew.rowHorizontalPadding)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Theme.Spacing.small) {
                Text(service.name)
                    .font(Theme.Typography.rowTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if service.needsRoot {
                    Text("ROOT")
                        .font(Theme.Typography.tag)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .help("Started with sudo. Overture never uses root, so only sudo brew services can control it.")
                }
            }

            Text(detailLine)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(service.command ?? service.statusTitle)
        }
    }

    private var detailLine: String {
        var parts = [service.statusTitle]
        if service.isUp, let pid = service.pid { parts.append("pid \(pid)") }
        if let command = service.command { parts.append(command) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var portPills: some View {
        if ports.isEmpty {
            Text(service.isUp ? "No ports" : "")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.tertiary)
        } else {
            HStack(spacing: Theme.Spacing.tight) {
                ForEach(ports.prefix(Theme.Homebrew.maximumPortPills), id: \.self) { port in
                    HomebrewPortPill(port: port) { openPort(port) }
                }
                if ports.count > Theme.Homebrew.maximumPortPills {
                    Text("+\(ports.count - Theme.Homebrew.maximumPortPills)")
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(.secondary)
                        .help(ports.dropFirst(Theme.Homebrew.maximumPortPills).map { ":\($0)" }.joined(separator: ", "))
                }
            }
        }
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
            HStack(spacing: Theme.Spacing.hairline) {
                Group {
                    if service.isUp {
                        RowIconButton(
                            symbolName: "stop.fill",
                            help: "Stop \(service.name), and stop it starting at login (brew services stop)",
                            tone: .red
                        ) { perform(.stop) }
                    } else {
                        RowIconButton(
                            symbolName: "play.fill",
                            help: "Start \(service.name) now and at every login (brew services start)",
                            tone: .green
                        ) { perform(.start) }
                    }
                    RowIconButton(symbolName: "arrow.clockwise", help: "Restart \(service.name) (brew services restart)") { perform(.restart) }
                }
                .disabled(service.needsRoot)

                RowIconButton(symbolName: "text.alignleft", help: hasLog ? "Open the log of \(service.name)" : "\(service.name) has not written a log", action: openLog)
                    .disabled(!hasLog)
            }
        }
    }
}

private struct HomebrewPortPill: View {
    let port: Int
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
                .background(Capsule().fill(color.opacity(0.18)))
        }
        .buttonStyle(.plain)
        .help("Open localhost:\(port) in the browser")
    }
}

private struct HomebrewGroupCaption: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(Theme.Typography.sectionTitle)
            .kerning(0.6)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Homebrew.rowHorizontalPadding)
            .padding(.top, Theme.Spacing.large)
            .padding(.bottom, Theme.Spacing.tight)
    }
}
