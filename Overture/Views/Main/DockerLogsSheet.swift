import AppKit
import SwiftUI

/// The last lines a container printed, both streams in time order, errors tinted red.
/// Follows the output while open; pausing holds the text still to read or select it.
struct DockerLogsSheet: View {
    @State private var viewModel: DockerLogsViewModel
    @Environment(\.dismiss) private var dismiss

    private static let bottomID = "docker-logs-bottom"

    init(container: DockerContainer, client: DockerControlling) {
        _viewModel = State(initialValue: DockerLogsViewModel(container: container, client: client))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            output
            Divider()
            footer
        }
        .frame(
            minWidth: Theme.Docker.logsSheetWidth,
            idealWidth: Theme.Docker.logsSheetWidth,
            minHeight: Theme.Docker.logsSheetHeight,
            idealHeight: Theme.Docker.logsSheetHeight
        )
        .task { await viewModel.follow() }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.medium) {
            StatusDot(tone: viewModel.container.state.tone, isActive: viewModel.container.state.isUp)
            VStack(alignment: .leading, spacing: 1) {
                Text(viewModel.container.name)
                    .font(Theme.Typography.rowTitle)
                Text(viewModel.container.image)
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Theme.Spacing.medium)

            Toggle("Follow", isOn: $viewModel.isFollowing)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(Theme.Typography.rowSubtitle)
                .help(viewModel.isFollowing
                    ? "Reloading every two seconds. Turn off to hold the text still."
                    : "Paused. Turn on to keep up with new output.")
        }
        .padding(Theme.Spacing.large)
    }

    @ViewBuilder
    private var output: some View {
        if !viewModel.hasLoaded {
            ProgressView("Reading logs…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.lines.isEmpty {
            EmptyStateView(
                symbolName: viewModel.errorMessage == nil ? "text.alignleft" : "exclamationmark.triangle",
                title: viewModel.errorMessage == nil ? "No output yet" : "The logs could not be read",
                message: viewModel.errorMessage ?? "This container has not printed anything."
            )
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(viewModel.lines.enumerated()), id: \.offset) { _, line in
                            Text(verbatim: line.text)
                                .font(Theme.Typography.dockerLog)
                                .foregroundStyle(line.isError ? Color(tone: .red) : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id(Self.bottomID)
                    }
                    .textSelection(.enabled)
                    .padding(Theme.Spacing.large)
                }
                .scrollIndicators(.never)
                .onAppear { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                .onChange(of: viewModel.lines) {
                    if viewModel.isFollowing { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.Spacing.medium) {
            if let error = viewModel.errorMessage, !viewModel.lines.isEmpty {
                Label("Could not refresh: \(error)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color(tone: .orange))
                    .lineLimit(1)
                    .help(error)
            } else {
                Text("Last \(viewModel.lines.count) of up to \(DockerLogsViewModel.lineLimit) lines")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Theme.Spacing.medium)

            Button("Copy All") {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(viewModel.text, forType: .string)
            }
            .disabled(viewModel.lines.isEmpty)

            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .font(Theme.Typography.rowSubtitle)
        .padding(Theme.Spacing.large)
    }
}
