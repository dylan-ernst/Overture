import SwiftUI

struct PortsView: View {
    let environment: AppEnvironment
    let chrome: SectionChrome

    @State private var viewModel: PortsViewModel

    init(environment: AppEnvironment, chrome: SectionChrome) {
        self.environment = environment
        self.chrome = chrome
        _viewModel = State(initialValue: PortsViewModel(coordinator: environment.coordinator))
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            content
        }
    }

    /// The section header with this screen's own controls on its trailing side. The search
    /// gives up width first, so the title keeps its place on a narrow window.
    private var toolbar: some View {
        SectionHeader(section: .ports, subtitle: MainSection.ports.subtitle, chrome: chrome) {
            SearchField(placeholder: "Search ports, services, PIDs", text: $viewModel.query)
                .frame(minWidth: 120, maxWidth: 240)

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
            .safeAreaInset(edge: .bottom) {
                HiddenPortsFooter(count: hiddenBackgroundCount) {
                    environment.settings.showAllPorts = true
                }
            }
        }
    }

    /// Filtering is never silent: say what was held back and offer it in one click.
    private var hiddenBackgroundCount: Int {
        environment.settings.showAllPorts ? 0 : viewModel.hiddenBackgroundCount
    }
}
