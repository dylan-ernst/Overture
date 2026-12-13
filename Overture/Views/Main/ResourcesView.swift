import SwiftUI

/// The popover's CPU and memory bars, opened up: the same two bars with every segment named,
/// then every process on the Mac, tagged with the segment it fills.
///
/// CPU is shown as a share of the whole Mac rather than of one core, so the rows under
/// "Your projects" add up to that segment of the bar.
struct ResourcesView: View {
    let environment: AppEnvironment
    let chrome: SectionChrome

    @State private var query = ""
    @State private var sort: ProcessSort = .cpu
    /// Nil shows everyone.
    @State private var owner: UsageOwner?

    private var allRows: [ProcessUsageRow] {
        ProcessUsage.rows(
            processes: environment.coordinator.snapshot.processes,
            services: environment.coordinator.visibleServices,
            coreCount: environment.systemUsage.coreCount
        )
    }

    var body: some View {
        let rows = allRows
        VStack(spacing: 0) {
            SectionHeader(section: .resources, subtitle: subtitle(rows), chrome: chrome) {
                SearchField(placeholder: "Search processes, projects, pids", text: $query)
                    .frame(minWidth: 120, maxWidth: 240)
            }

            // The popover's own two bars. Hovering a segment names it, so no legend takes room
            // from the list.
            SystemUsagePanel(monitor: environment.systemUsage)
                .padding(.horizontal, Theme.Overview.pagePadding)
                .padding(.bottom, Theme.Spacing.small + 2)
                .zIndex(1)

            filterRow(rows)
            processList(rows)
        }
        // The bars move every two seconds while this page is open, as they do in the popover.
        .task {
            await environment.systemUsage.keepFast(while: { MainWindowView.isMainWindowVisible })
        }
    }

    private func subtitle(_ rows: [ProcessUsageRow]) -> String {
        guard !rows.isEmpty else { return MainSection.resources.subtitle }
        return "\(rows.count) processes running"
    }

    // MARK: Filters

    private func filterRow(_ rows: [ProcessUsageRow]) -> some View {
        HStack(spacing: Theme.Spacing.medium) {
            Picker("Show", selection: $owner) {
                Text("All \(rows.count)").tag(UsageOwner?.none)
                ForEach(UsageOwner.allCases) { owner in
                    Text("\(owner.title) \(rows.filter { $0.owner == owner }.count)").tag(UsageOwner?.some(owner))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Spacer(minLength: 0)

            Picker("Sort by", selection: $sort) {
                ForEach(ProcessSort.allCases) { sort in
                    Text(sort.rawValue).tag(sort)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
        .controlSize(.small)
        .padding(.horizontal, Theme.Overview.pagePadding)
        .padding(.bottom, Theme.Spacing.small + 2)
    }

    // MARK: List

    @ViewBuilder
    private func processList(_ rows: [ProcessUsageRow]) -> some View {
        let visible = ProcessUsage.visible(rows, owner: owner, query: query, sort: sort)

        VStack(spacing: 0) {
            ProcessColumnHeader(sort: sort)
            Divider()

            if rows.isEmpty {
                EmptyStateView(
                    symbolName: "cpu",
                    title: "No reading yet",
                    message: "Processes appear after the first scan, which runs every few seconds."
                )
            } else if visible.isEmpty {
                EmptyStateView(
                    symbolName: "magnifyingglass",
                    title: "No match",
                    message: "No process under this filter matches that search."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { row in
                            ProcessUsageRowView(row: row)
                        }
                    }
                    .padding(Theme.Resources.listInset)
                }
                // House rule: no native scrollbar anywhere in the app.
                .scrollIndicators(.never)
            }

            Divider()
            totals(visible)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardSurface(cornerRadius: Theme.Resources.cardRadius)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Resources.cardRadius, style: .continuous))
        .padding(.horizontal, Theme.Overview.pagePadding)
        .padding(.bottom, Theme.Overview.pagePadding)
    }

    /// The sum of what is listed, on one line. Why it does not match the bars exactly is on
    /// hover rather than in a paragraph that would take rows from the list.
    private func totals(_ visible: [ProcessUsageRow]) -> some View {
        let cpu = visible.reduce(0) { $0 + $1.machineCPU }
        let memory = visible.reduce(UInt64(0)) { $0 + $1.process.residentMemoryBytes }

        return HStack(spacing: Theme.Spacing.medium) {
            Image(systemName: "info.circle")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.secondary)
                .help("System CPU time and wired, compressed and cached memory belong to macOS itself, so no row holds them. Memory is each process's resident size, which counts shared memory in every process using it.")

            Spacer(minLength: Theme.Spacing.medium)

            Text("\(visible.count) listed")
                .font(Theme.Typography.metric)
                .foregroundStyle(.secondary)
            Text(String(format: "%.1f%%", cpu * 100))
                .font(Theme.Typography.metric)
                .frame(width: Theme.Resources.cpuColumn, alignment: .trailing)
            Text(Format.memory(memory))
                .font(Theme.Typography.metric)
                .frame(width: Theme.Resources.memoryColumn, alignment: .trailing)
        }
        .padding(.horizontal, Theme.Resources.rowHorizontalPadding + Theme.Resources.listInset)
        .padding(.vertical, Theme.Spacing.tight + 2)
    }
}

/// Column titles over the list, on the same fixed columns as the rows.
private struct ProcessColumnHeader: View {
    let sort: ProcessSort

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            // Zero height: a bare `Color` takes all the height it is offered.
            Color.clear.frame(width: Theme.Resources.swatchColumn, height: 0)
            Text("Process").frame(maxWidth: .infinity, alignment: .leading)
            Text("PID").frame(width: Theme.Resources.pidColumn, alignment: .trailing)
            Text("User").frame(width: Theme.Resources.userColumn, alignment: .leading)
            title("CPU of Mac", isSorted: sort == .cpu)
                .frame(width: Theme.Resources.cpuColumn, alignment: .trailing)
            title("Memory", isSorted: sort == .memory)
                .frame(width: Theme.Resources.memoryColumn, alignment: .trailing)
        }
        .font(Theme.Typography.sectionTitle)
        .foregroundStyle(.secondary)
        .padding(.horizontal, Theme.Resources.rowHorizontalPadding + Theme.Resources.listInset)
        .padding(.vertical, Theme.Spacing.small)
    }

    private func title(_ text: String, isSorted: Bool) -> some View {
        HStack(spacing: 2) {
            Text(text)
            if isSorted {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
        }
        .foregroundStyle(isSorted ? .primary : .secondary)
    }
}

private struct ProcessUsageRowView: View {
    let row: ProcessUsageRow

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            UsageSwatch(shade: row.owner.shade)
                .frame(width: Theme.Resources.swatchColumn)
                .help(row.owner.title)

            VStack(alignment: .leading, spacing: 1) {
                Text(row.process.name)
                    .font(Theme.Typography.rowTitle)
                    .lineLimit(1)
                Text(detail)
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(String(row.process.pid))
                .font(Theme.Typography.metric)
                .foregroundStyle(.secondary)
                .frame(width: Theme.Resources.pidColumn, alignment: .trailing)

            Text(row.process.user)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: Theme.Resources.userColumn, alignment: .leading)

            Text(String(format: "%.1f%%", row.machineCPU * 100))
                .font(Theme.Typography.metric)
                .frame(width: Theme.Resources.cpuColumn, alignment: .trailing)
                .help("\(Format.cpu(row.process.cpuPercent)) of one core")

            Text(Format.memory(row.process.residentMemoryBytes))
                .font(Theme.Typography.metric)
                .frame(width: Theme.Resources.memoryColumn, alignment: .trailing)
        }
        .padding(.horizontal, Theme.Resources.rowHorizontalPadding)
        .frame(height: Theme.Resources.rowHeight)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.05 : 0))
        }
        .onHover { isHovering = $0 }
        .help(row.process.commandLine)
        .contextMenu {
            Button("Copy Command Line") { copy(row.process.commandLine) }
            Button("Copy PID") { copy(String(row.process.pid)) }
            if row.process.executablePath.hasPrefix("/") {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.process.executablePath)])
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The project for one of the user's services, otherwise where it runs from.
    private var detail: String {
        if let project = row.projectName { return "\(project) · \(row.process.argumentsOnly)" }
        return row.process.executablePath
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
