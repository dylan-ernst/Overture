import SwiftUI

/// The popover's content. Compact by design: search, what is running, and the few actions
/// worth having one click away. Everything else lives in the main window.
struct MenuBarContentView: View {
    let environment: AppEnvironment
    /// Closes the popover and promotes the app before the window opens, both AppKit jobs.
    let willOpenMainWindow: () -> Void

    @State private var viewModel: MenuBarViewModel
    @Environment(\.openWindow) private var openWindow

    init(environment: AppEnvironment, willOpenMainWindow: @escaping () -> Void) {
        self.environment = environment
        self.willOpenMainWindow = willOpenMainWindow
        _viewModel = State(
            initialValue: MenuBarViewModel(
                coordinator: environment.coordinator,
                settings: environment.settings
            )
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            body(for: viewModel.services)
            Divider()
            footer
        }
        .frame(width: Theme.Size.menuBarWidth)
        .terminationConfirmation(environment.actions)
    }

    private var header: some View {
        VStack(spacing: Theme.Spacing.small) {
            HStack(spacing: Theme.Spacing.small) {
                Text("Overture")
                    .font(.system(size: 13, weight: .semibold))

                if viewModel.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.6)
                        .frame(width: 10, height: 10)
                }

                Spacer()

                Text(summaryText)
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(Theme.Motion.standard, value: summaryText)
            }

            SearchField(placeholder: "Search ports, services, PIDs", text: $viewModel.query)
        }
        .padding(Theme.Spacing.medium)
    }

    @ViewBuilder
    private func body(for services: [DevService]) -> some View {
        if let message = viewModel.lastErrorMessage {
            MenuBarNotice(
                symbolName: "exclamationmark.triangle.fill",
                tone: .red,
                text: message
            )
            .padding(Theme.Spacing.medium)
        } else if services.isEmpty {
            Text(viewModel.query.isEmpty ? "Nothing is listening right now." : "No service matches that search.")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.medium)
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(services) { service in
                        ServiceRow(
                            service: service,
                            isConflicted: viewModel.conflicts.contains { $0.port == service.port },
                            style: .compact,
                            actions: environment.actions
                        )
                    }
                }
                .padding(.horizontal, Theme.Spacing.small)
                .padding(.vertical, Theme.Spacing.small)
            }
            .frame(maxHeight: Theme.Size.menuBarMaxListHeight)

            if viewModel.hiddenServiceCount > 0 {
                Button {
                    openMainWindow()
                } label: {
                    Text("\(viewModel.hiddenServiceCount) more in the main window")
                        .font(Theme.Typography.rowSubtitle)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Theme.Spacing.medium)
                .padding(.bottom, Theme.Spacing.small)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.Spacing.small) {
            MenuBarActionButton(title: "Open Overture", symbolName: "macwindow") {
                openMainWindow()
            }

            MenuBarActionButton(title: "Refresh", symbolName: "arrow.clockwise") {
                Task { await environment.coordinator.refresh() }
            }

            Spacer()

            MenuBarActionButton(title: "Quit", symbolName: "power") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(Theme.Spacing.medium)
    }

    private var summaryText: String {
        if !viewModel.conflicts.isEmpty {
            return "\(viewModel.conflicts.count) port conflict\(viewModel.conflicts.count == 1 ? "" : "s")"
        }
        let count = viewModel.totalServiceCount
        return count == 1 ? "1 service" : "\(count) services"
    }

    private func openMainWindow() {
        willOpenMainWindow()
        openWindow(id: MainWindowView.windowID)
    }
}

/// Inline notice used for errors and warnings inside the dropdown, so a failure is never silent.
struct MenuBarNotice: View {
    let symbolName: String
    let tone: AccentTone
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.small) {
            Image(systemName: symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(tone: tone))

            Text(text)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(Color(tone: tone).opacity(0.1))
        }
    }
}

struct MenuBarActionButton: View {
    let title: String
    let symbolName: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.tight) {
                Image(systemName: symbolName)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, Theme.Spacing.small)
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.08 : 0))
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
    }
}
