import SwiftUI

struct ProcessesView: View {
    let environment: AppEnvironment

    @State private var viewModel: ProcessesViewModel

    init(environment: AppEnvironment) {
        self.environment = environment
        _viewModel = State(initialValue: ProcessesViewModel(coordinator: environment.coordinator))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.medium) {
                SearchField(placeholder: "Search processes", text: $viewModel.query)
                    .frame(maxWidth: 320)

                Spacer()

                Toggle("Only processes with ports", isOn: $viewModel.onlyProcessesWithPorts)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(Theme.Typography.rowSubtitle)
            }
            .padding(Theme.Spacing.medium)

            Divider()

            if viewModel.processes.isEmpty {
                EmptyStateView(
                    symbolName: "list.bullet.rectangle",
                    title: "No processes to show",
                    message: "Nothing matches the current filter."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(viewModel.processes) { process in
                            ProcessRow(process: process, ports: viewModel.ports(for: process))
                        }
                    }
                    .padding(Theme.Spacing.medium)
                }
            }
        }
    }
}

private struct ProcessRow: View {
    let process: SystemProcess
    let ports: [Int]

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            ServiceIconTile(symbolName: "terminal.fill", tone: .gray)

            VStack(alignment: .leading, spacing: 1) {
                Text(process.name)
                    .font(Theme.Typography.rowTitle)
                    .lineLimit(1)

                Text(subtitle)
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Theme.Spacing.small)

            MetricLabel(symbolName: "cpu", value: Format.cpu(process.cpuPercent), help: "CPU usage")
            MetricLabel(symbolName: "memorychip", value: Format.memory(process.residentMemoryBytes), help: "Memory")
            MetricLabel(symbolName: "clock", value: Format.uptime(process.uptime), help: "Uptime")
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, Theme.Spacing.small)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.06 : 0))
        }
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.standard, value: isHovering)
    }

    private var subtitle: String {
        var parts = ["PID \(process.pid)"]
        if !ports.isEmpty {
            parts.append("ports " + ports.map(String.init).joined(separator: ", "))
        }
        parts.append(process.argumentsOnly.isEmpty ? process.executablePath : process.argumentsOnly)
        return parts.joined(separator: "  ·  ")
    }
}
