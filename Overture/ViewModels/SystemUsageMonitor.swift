import Foundation
import Observation

/// The whole machine's CPU and memory for the popover's usage bars, and the memory pressure
/// alert.
///
/// Every two seconds while the popover is open, every thirty otherwise, which is only there
/// to notice memory pressure. A sample is three system calls and starts no process.
@MainActor
@Observable
final class SystemUsageMonitor {
    private(set) var cpu: UsageBreakdown?
    private(set) var memory: UsageBreakdown?
    /// Why the last sample failed, shown in place of the bars.
    private(set) var errorMessage: String?

    private let reader: SystemStatsReading
    private let coordinator: ScanCoordinator
    private let activity: ActivityLog
    private let visibleInterval: Duration
    private let hiddenInterval: Duration
    private var isVisible = false
    /// Set while the CPU & Memory page is open, and asked each tick, since the page's task
    /// outlives the window closing.
    private var isPageShowing: (@MainActor () -> Bool)?
    private var lastTicks: CPUTicks?
    private var lastPressure: MemoryPressure = .normal
    private var loopTask: Task<Void, Never>?

    init(
        reader: SystemStatsReading,
        coordinator: ScanCoordinator,
        activity: ActivityLog,
        visibleInterval: Duration = .seconds(2),
        hiddenInterval: Duration = .seconds(30)
    ) {
        self.reader = reader
        self.coordinator = coordinator
        self.activity = activity
        self.visibleInterval = visibleInterval
        self.hiddenInterval = hiddenInterval
    }

    func start() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.sample()
                await self.waitForNextSample()
            }
        }
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
    }

    /// Called by the popover as it opens and closes. Opening samples straight away, so the
    /// bars are current the moment they show rather than up to thirty seconds old.
    func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        if visible { sample() }
    }

    /// Holds the fast pace for as long as the calling task runs and `isShowing` is true.
    func keepFast(while isShowing: @escaping @MainActor () -> Bool) async {
        isPageShowing = isShowing
        defer { isPageShowing = nil }
        sample()
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                return
            }
        }
    }

    var coreCount: Int { reader.coreCount }

    /// One reading of everything. Public so tests can drive it without the timer.
    func sample() {
        do {
            let ticks = try reader.cpuTicks()
            let memoryReading = try reader.memory()
            let projects = Self.projectUsage(of: coordinator.visibleServices, in: coordinator.snapshot.processes)

            if let lastTicks, let reading = ticks.usage(since: lastTicks) {
                cpu = .cpu(reading, projectCPUPercent: projects.cpuPercent, coreCount: reader.coreCount)
            }
            lastTicks = ticks
            memory = .memory(memoryReading, projectBytes: projects.memoryBytes)
            errorMessage = nil
            checkPressure(memoryReading)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// CPU and memory of every process behind a service the user can see, counting each
    /// process once, by the same rule the CPU & Memory page uses to tag its rows.
    nonisolated static func projectUsage(of services: [DevService], in processes: [SystemProcess]) -> ResourceUsage {
        let pids = Set(ProcessUsage.projectMembers(of: services, in: processes).keys)

        var usage = ResourceUsage.zero
        for process in processes where pids.contains(process.pid) {
            usage = usage + ResourceUsage(cpuPercent: process.cpuPercent, memoryBytes: process.residentMemoryBytes, processCount: 1)
        }
        return usage
    }

    // MARK: Private

    /// Sleeps in one second slices, so opening the popover moves straight to the faster pace.
    private func waitForNextSample() async {
        var waited = Duration.zero
        while !Task.isCancelled {
            let isFast = isVisible || (isPageShowing?() ?? false)
            let target = isFast ? visibleInterval : hiddenInterval
            guard waited < target else { return }
            let slice = min(.seconds(1), target - waited)
            do {
                try await Task.sleep(for: slice)
            } catch {
                return
            }
            waited += slice
        }
    }

    /// Alerts once when the kernel reports pressure, and again only after it has eased.
    private func checkPressure(_ memory: MemoryReading) {
        guard let pressure = reader.memoryPressure() else { return }
        defer { lastPressure = pressure }
        guard lastPressure == .normal, pressure != .normal else { return }

        let level = pressure == .critical ? "critical" : "high"
        let used = Format.memory(memory.used)
        let total = Format.memory(memory.total)
        activity.record(
            .warning,
            "Memory pressure on this Mac is \(level), with \(used) of \(total) in use. Stopping a service you are not using frees some.",
            about: .system,
            alert: .memoryPressure
        )
    }
}
