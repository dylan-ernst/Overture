import SwiftUI

struct PortsView: View {
    let environment: AppEnvironment

    @State private var viewModel: PortsViewModel

    init(environment: AppEnvironment) {
        self.environment = environment
        _viewModel = State(
            initialValue: PortsViewModel(
                coordinator: environment.coordinator,
                settings: environment.settings
            )
        )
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

            Toggle("System ports", isOn: Binding(
                get: { environment.settings.showSystemPorts },
                set: { environment.settings.showSystemPorts = $0 }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(Theme.Typography.rowSubtitle)
            .help("Include ports below 1024 and processes owned by macOS")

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
        }
    }
}
