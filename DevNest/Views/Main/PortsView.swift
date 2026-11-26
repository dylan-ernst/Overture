import SwiftUI

struct PortsView: View {
    let environment: AppEnvironment

    @State private var viewModel: PortsViewModel

    init(environment: AppEnvironment) {
        self.environment = environment
        _viewModel = State(initialValue: PortsViewModel(coordinator: environment.coordinator))
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
    }

    private var toolbar: some View {
        HStack(spacing: Theme.Spacing.medium) {
            SearchField(placeholder: "Search ports, services, PIDs", text: $viewModel.query)
                .frame(maxWidth: 320)

            Spacer()

            Toggle("Everything", isOn: Binding(
                get: { environment.settings.showAllPorts },
                set: { environment.settings.showAllPorts = $0 }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(Theme.Typography.rowSubtitle)
            .help("Also show macOS daemons, sync agents and other apps that hold a port")

            Picker("Sort", selection: $viewModel.sort) {
                ForEach(ServiceSortOption.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 110)

            Button {
                viewModel.ascending.toggle()
            } label: {
                Image(systemName: viewModel.ascending ? "arrow.up" : "arrow.down")
            }
            .buttonStyle(.borderless)
            .help(viewModel.ascending ? "Ascending" : "Descending")
        }
        .padding(Theme.Spacing.medium)
    }

    @ViewBuilder
    private var content: some View {
        if let message = environment.coordinator.lastErrorMessage {
            EmptyStateView(
                symbolName: "exclamationmark.triangle",
                title: "The scan failed",
                message: message,
                actionTitle: "Try again"
            ) {
                Task { await environment.coordinator.refresh() }
            }
        } else if viewModel.services.isEmpty {
            EmptyStateView(
                symbolName: viewModel.isEmptyBecauseOfSearch ? "magnifyingglass" : "powersleep",
                title: viewModel.isEmptyBecauseOfSearch ? "No match" : "Nothing is listening",
                message: viewModel.isEmptyBecauseOfSearch
                    ? "No listening port matches that search."
                    : "Start a development server and it shows up here on the next refresh."
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(viewModel.services) { service in
                        ServiceRow(
                            service: service,
                            isConflicted: viewModel.conflictedPorts.contains(service.port),
                            style: .full,
                            actions: environment.actions
                        )
                    }
                }
                .padding(Theme.Spacing.medium)
            }
            .safeAreaInset(edge: .bottom) { hiddenFooter }
        }
    }

    /// Filtering is never silent: say what was held back and offer it in one click.
    @ViewBuilder
    private var hiddenFooter: some View {
        if !environment.settings.showAllPorts, viewModel.hiddenBackgroundCount > 0 {
            HStack(spacing: Theme.Spacing.tight) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 9))
                Text("\(viewModel.hiddenBackgroundCount) background \(viewModel.hiddenBackgroundCount == 1 ? "port" : "ports") hidden")
                Button("Show") { environment.settings.showAllPorts = true }
                    .buttonStyle(.link)
                Spacer()
            }
            .font(Theme.Typography.rowSubtitle)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Spacing.medium)
            .padding(.vertical, Theme.Spacing.small)
            .background(.bar)
        }
    }
}
