import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The session's activity: what Overture did and noticed, filterable by what it was about.
struct LogsView: View {
    let environment: AppEnvironment
    let chrome: SectionChrome

    @State private var viewModel: LogsViewModel
    @State private var selectedID: ActivityEvent.ID?
    @State private var exportFailure: String?

    init(environment: AppEnvironment, chrome: SectionChrome) {
        self.environment = environment
        self.chrome = chrome
        _viewModel = State(initialValue: LogsViewModel(activity: environment.activity))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            controls
            list
        }
        .alert(
            "The log could not be exported",
            isPresented: Binding(get: { exportFailure != nil }, set: { if !$0 { exportFailure = nil } }),
            presenting: exportFailure
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }

    // MARK: Header

    private var header: some View {
        SectionHeader(section: .logs, subtitle: MainSection.logs.subtitle, chrome: chrome) {
            HStack(spacing: Theme.Spacing.small) {
                LogsHeaderButton(symbolName: "trash", title: "Clear") {
                    selectedID = nil
                    viewModel.clear()
                }
                .disabled(!viewModel.hasAnyEvents)
                .help("Clear this session's activity, here and on the Overview")

                LogsHeaderButton(symbolName: "square.and.arrow.up", title: "Export…", action: export)
                    .disabled(viewModel.visibleEvents.isEmpty)
                    .help("Save the entries shown below as a text file")

                LiveButton(isLive: viewModel.isLive, newCount: viewModel.newWhilePaused) {
                    viewModel.toggleLive()
                }
            }
        }
    }

    // MARK: Filter and search

    private var controls: some View {
        HStack(spacing: Theme.Spacing.large) {
            LogsFilterTabs(selection: $viewModel.filter)
                .fixedSize()
            LogsSearchField(text: $viewModel.query)
        }
        .padding(.horizontal, Theme.Overview.pagePadding)
        .padding(.top, Theme.Spacing.small)
        .padding(.bottom, Theme.Spacing.large)
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        let events = viewModel.visibleEvents

        Group {
            if events.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                            LogRow(
                                event: event,
                                isSelected: selectedID == event.id,
                                // The line under a row is hidden when either side is
                                // highlighted, so the selection reads as one shape.
                                showsSeparator: index < events.count - 1
                                    && selectedID != event.id
                                    && selectedID != events[index + 1].id
                            )
                            .onTapGesture {
                                selectedID = selectedID == event.id ? nil : event.id
                            }
                            .contextMenu { rowMenu(event) }
                        }
                    }
                    .padding(Theme.Logs.listInset)
                }
                // House rule: no native scrollbar anywhere in the app.
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardSurface(cornerRadius: Theme.Logs.cardRadius)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Logs.cardRadius, style: .continuous))
        .padding(.horizontal, Theme.Overview.pagePadding)
        .padding(.bottom, Theme.Overview.pagePadding)
    }

    @ViewBuilder
    private var emptyState: some View {
        if viewModel.isEmptyBecauseOfFilter {
            EmptyStateView(
                symbolName: "magnifyingglass",
                title: "No match",
                message: viewModel.query.isEmpty
                    ? "Nothing under \(viewModel.filter.title) yet this session."
                    : "No entry under \(viewModel.filter.title) matches that search."
            )
        } else {
            EmptyStateView(
                symbolName: "text.alignleft",
                title: "Nothing logged yet",
                message: viewModel.isLive
                    ? "Starts, stops, ports opening and closing and workspace changes appear here as they happen."
                    : "The log is paused. Press Paused to catch up."
            )
        }
    }

    @ViewBuilder
    private func rowMenu(_ event: ActivityEvent) -> some View {
        Button("Copy Message") { copyToPasteboard(event.message) }
        Button("Copy Line") { copyToPasteboard(LogExport.text(for: [event])) }
    }

    /// Straight to the pasteboard. Going through `ServiceActions.copy` would log a "Copied"
    /// entry into the very list being copied from.
    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text.trimmingCharacters(in: .newlines), forType: .string)
    }

    // MARK: Export

    private func export() {
        let text = viewModel.exportText()
        let count = viewModel.visibleEvents.count

        let panel = NSSavePanel()
        panel.title = "Export Activity"
        panel.nameFieldStringValue = LogExport.suggestedFileName()
        panel.allowedContentTypes = [.log]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            environment.activity.record(
                .success,
                "Exported \(count) \(count == 1 ? "entry" : "entries") to \(url.lastPathComponent).",
                about: .system
            )
        } catch {
            exportFailure = error.localizedDescription
        }
    }
}

// MARK: - Row

private struct LogRow: View {
    let event: ActivityEvent
    let isSelected: Bool
    let showsSeparator: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            Image(systemName: Self.symbolName(for: event.kind))
                .font(.system(size: Theme.Logs.kindGlyph, weight: .regular))
                .foregroundStyle(Color(tone: event.kind.tone))
                .frame(width: Theme.Logs.kindColumn)
                .accessibilityHidden(true)

            Text(event.message)
                .font(Theme.Typography.logMessage)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(event.message)

            LogTag(subject: event.subject)
                .frame(width: Theme.Logs.tagColumn, alignment: .leading)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(Format.relative(event.date, now: context.date))
                    .font(Theme.Typography.logTime)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: Theme.Logs.timeColumn, alignment: .trailing)
            .help(event.date.formatted(date: .abbreviated, time: .standard))
        }
        .padding(.horizontal, Theme.Logs.rowHorizontalPadding)
        .frame(minHeight: Theme.Logs.rowHeight)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Theme.Radius.medium - 2, style: .continuous)
                    .fill(Theme.Surface.logSelection(colorScheme))
            }
        }
        .overlay(alignment: .bottom) {
            if showsSeparator {
                Rectangle()
                    .fill(Theme.Surface.cardStroke(colorScheme))
                    .frame(height: 1)
                    .padding(.horizontal, Theme.Logs.rowHorizontalPadding)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(LogExport.levelName(event.kind).capitalized): \(event.message), \(event.subject.tagTitle)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// Circled glyphs throughout, so the column reads as one set. Kept here rather than on
    /// `ActivityEvent.Kind`, whose octagon the Overview card still uses.
    static func symbolName(for kind: ActivityEvent.Kind) -> String {
        switch kind {
        case .info: "info.circle"
        case .success: "checkmark.circle"
        case .warning: "exclamationmark.triangle"
        case .failure: "xmark.circle"
        }
    }
}

/// The pill naming what an event was about. A project wears its favicon or symbol, a
/// workspace event the Workspaces section's layers; the rest are text alone.
private struct LogTag: View {
    let subject: ActivitySubject

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 5) {
            icon
            Text(subject.tagTitle)
                .font(Theme.Typography.logTag)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, Theme.Spacing.small + 1)
        .frame(height: Theme.Logs.tagHeight)
        .background {
            Capsule().fill(Theme.Surface.logTag(colorScheme))
        }
        .help(subject.tagTitle)
    }

    @ViewBuilder
    private var icon: some View {
        switch subject {
        case .service(let project?):
            WorkspaceIconTile(
                symbolName: project.symbolName,
                faviconURL: project.prefersSymbol ? nil : FaviconCache.shared.favicon(in: project.directoryPath),
                tone: project.tone,
                size: Theme.Logs.tagIcon
            )
        case .workspace:
            Image(systemName: MainSection.workspaces.symbolName)
                .font(.system(size: Theme.Logs.tagIcon - 2, weight: .regular))
                .accessibilityHidden(true)
        case .system, .port, .service(nil):
            EmptyView()
        }
    }
}

// MARK: - Controls

/// A bordered header button with an icon and a label, the height of the header's tiles.
private struct LogsHeaderButton: View {
    let symbolName: String
    let title: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            LogsHeaderButtonLabel {
                Image(systemName: symbolName)
                    .font(.system(size: Theme.Logs.headerButtonGlyph, weight: .regular))
                Text(title)
            }
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }
}

/// Green while following, gray with a count of what arrived once paused.
private struct LiveButton: View {
    let isLive: Bool
    let newCount: Int
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            LogsHeaderButtonLabel(accent: isLive ? Theme.Surface.liveAccent(colorScheme) : nil) {
                Circle()
                    .fill(isLive ? Color.green : Color.secondary)
                    .frame(width: Theme.Logs.liveDot, height: Theme.Logs.liveDot)
                Text(title)
                    .monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .animation(Theme.Motion.standard, value: isLive)
        .help(isLive ? "Pause, so the list stops moving while you read" : "Resume and catch up")
        .accessibilityLabel(isLive ? "Live" : "Paused")
        .accessibilityValue(newCount > 0 ? "\(newCount) new" : "")
    }

    private var title: String {
        if isLive { return "Live" }
        return newCount > 0 ? "Paused · \(newCount) new" : "Paused"
    }
}

private struct LogsHeaderButtonLabel<Content: View>: View {
    var accent: Color?
    @ViewBuilder var content: Content

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: Theme.Spacing.small - 1) {
            content
        }
        .font(Theme.Typography.logHeaderButton)
        .foregroundStyle(.primary)
        .padding(.horizontal, Theme.Spacing.medium)
        .frame(height: Theme.Size.sectionHeaderTile)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.medium - 2, style: .continuous)
                .fill(accent?.opacity(0.10) ?? Theme.Surface.card(colorScheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.medium - 2, style: .continuous)
                .strokeBorder(accent?.opacity(0.45) ?? Theme.Surface.cardStroke(colorScheme))
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.medium - 2, style: .continuous))
    }
}

/// All, Services, Ports, Projects. Drawn rather than a system segmented picker so it
/// matches the cards around it.
private struct LogsFilterTabs: View {
    @Binding var selection: LogFilter

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(LogFilter.allCases) { filter in
                Button {
                    selection = filter
                } label: {
                    Text(filter.title)
                        .font(Theme.Typography.logControl)
                        .foregroundStyle(selection == filter ? .primary : .secondary)
                        .padding(.horizontal, Theme.Logs.tabHorizontalPadding)
                        .frame(height: Theme.Logs.controlHeight - 8)
                        .background {
                            if selection == filter {
                                RoundedRectangle(cornerRadius: Theme.Radius.small + 1, style: .continuous)
                                    .fill(Theme.Surface.logTabSelection(colorScheme))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == filter ? [.isSelected] : [])
            }
        }
        .padding(4)
        .frame(height: Theme.Logs.controlHeight)
        .cardSurface(cornerRadius: Theme.Radius.medium)
        .animation(Theme.Motion.standard, value: selection)
    }
}

/// The page-sized search field, the height of the filter tabs beside it. The shared
/// `SearchField` is sized for the menu bar.
private struct LogsSearchField: View {
    @Binding var text: String

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.secondary)

            TextField("Search logs…", text: $text)
                .textFieldStyle(.plain)
                .font(Theme.Typography.logControl)
                .focused($isFocused)
                .onSubmit { isFocused = false }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Theme.Spacing.medium)
        .frame(maxWidth: .infinity, minHeight: Theme.Logs.controlHeight, maxHeight: Theme.Logs.controlHeight)
        .cardSurface(cornerRadius: Theme.Radius.medium)
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
        .animation(Theme.Motion.standard, value: text.isEmpty)
    }
}
