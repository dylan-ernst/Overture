import XCTest
@testable import Overture

private struct NoScanner: SystemScanning {
    func scan() async throws -> SystemSnapshot { .empty }
}

/// Hands back whatever the test last set, so a sample can be steered reading by reading.
private final class SteeredReader: SystemStatsReading, @unchecked Sendable {
    var ticks = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
    var memoryReading = MemoryReading(total: 16 << 30, app: 6 << 30, wired: 2 << 30, compressed: 1 << 30, cached: 3 << 30)
    var pressure: MemoryPressure? = .normal
    var failure: Error?
    let coreCount = 8

    func memory() throws -> MemoryReading {
        if let failure { throw failure }
        return memoryReading
    }

    func cpuTicks() throws -> CPUTicks {
        if let failure { throw failure }
        return ticks
    }

    func memoryPressure() -> MemoryPressure? { pressure }
}

final class SystemUsageMathTests: XCTestCase {
    func testCPUUsageIsTheShareOfTicksBetweenTwoReadings() throws {
        let earlier = CPUTicks(user: 100, system: 50, idle: 800, nice: 0)
        let later = CPUTicks(user: 150, system: 75, idle: 925, nice: 0)

        let reading = try XCTUnwrap(later.usage(since: earlier))

        XCTAssertEqual(reading.user, 0.25, accuracy: 0.0001)
        XCTAssertEqual(reading.system, 0.125, accuracy: 0.0001)
        XCTAssertEqual(reading.busy, 0.375, accuracy: 0.0001)
    }

    func testCPUCountersThatWrapStillGiveTheRightDifference() throws {
        let earlier = CPUTicks(user: .max - 9, system: 0, idle: .max - 29, nice: 0)
        let later = CPUTicks(user: 10, system: 0, idle: 10, nice: 0)

        let reading = try XCTUnwrap(later.usage(since: earlier))

        XCTAssertEqual(reading.user, 20.0 / 60.0, accuracy: 0.0001)
    }

    func testNoTimeBetweenReadingsGivesNoReading() {
        let ticks = CPUTicks(user: 5, system: 5, idle: 5, nice: 5)
        XCTAssertNil(ticks.usage(since: ticks))
    }

    func testProjectsAreDrawnOutOfTheUserShareAndCappedByIt() {
        let reading = CPUReading(user: 0.10, system: 0.05)

        // 200% of one core on an eight core Mac is 25% of the machine, more than the user
        // share this interval saw, so it is held to that share.
        let breakdown = UsageBreakdown.cpu(reading, projectCPUPercent: 200, coreCount: 8)
        let fractions = Dictionary(uniqueKeysWithValues: breakdown.segments.map { ($0.id, $0.fraction) })

        XCTAssertEqual(fractions["projects"]!, 0.10, accuracy: 0.0001)
        XCTAssertEqual(fractions["apps"]!, 0, accuracy: 0.0001)
        XCTAssertEqual(fractions["system"]!, 0.05, accuracy: 0.0001)
        XCTAssertEqual(fractions["idle"]!, 0.85, accuracy: 0.0001)
        XCTAssertEqual(breakdown.summary, "15%")
    }

    func testMemorySegmentsCoverAllOfPhysicalMemory() {
        let gib: UInt64 = 1 << 30
        let reading = MemoryReading(total: 16 * gib, app: 6 * gib, wired: 2 * gib, compressed: gib, cached: 3 * gib)

        let breakdown = UsageBreakdown.memory(reading, projectBytes: 2 * gib)
        let total = breakdown.segments.reduce(0) { $0 + $1.fraction }
        let fractions = Dictionary(uniqueKeysWithValues: breakdown.segments.map { ($0.id, $0.fraction) })

        XCTAssertEqual(total, 1, accuracy: 0.0001)
        XCTAssertEqual(fractions["projects"]!, 2.0 / 16, accuracy: 0.0001)
        XCTAssertEqual(fractions["apps"]!, 4.0 / 16, accuracy: 0.0001)
        XCTAssertEqual(fractions["free"]!, 4.0 / 16, accuracy: 0.0001)
        XCTAssertEqual(breakdown.summary, "9.0 of 16 GB")
        XCTAssertNil(breakdown.segments.last?.shade, "Free is the bare track, not a coloured segment")
    }

    func testProjectMemoryNeverOverflowsAppMemory() {
        let reading = MemoryReading(total: 100, app: 10, wired: 0, compressed: 0, cached: 0)

        let breakdown = UsageBreakdown.memory(reading, projectBytes: 50)

        XCTAssertEqual(breakdown.segments.first { $0.id == "projects" }?.fraction ?? -1, 0.10, accuracy: 0.0001)
        XCTAssertEqual(breakdown.segments.first { $0.id == "apps" }?.fraction ?? -1, 0, accuracy: 0.0001)
    }

    func testProjectUsageCountsEachServiceGroupOnce() {
        func process(_ pid: Int32, group: Int32, cpu: Double, memory: UInt64) -> SystemProcess {
            SystemProcess(pid: pid, parentPID: 1, user: "dylan", cpuPercent: cpu, residentMemoryBytes: memory,
                          uptime: 10, executablePath: "/usr/bin/node", commandLine: "node", processGroup: group)
        }
        let server = process(100, group: 90, cpu: 10, memory: 100)
        let worker = process(101, group: 90, cpu: 5, memory: 50)
        let unrelated = process(200, group: 200, cpu: 80, memory: 900)
        // Two ports on one process must not count it twice.
        let services = [3000, 3001].map { port in
            DevService(port: port, networkProtocol: .tcp, addresses: ["127.0.0.1"], pid: 100, fallbackProcessName: "node",
                       process: server, framework: nil, project: nil)
        }

        let usage = SystemUsageMonitor.projectUsage(of: services, in: [server, worker, unrelated])

        XCTAssertEqual(usage.cpuPercent, 15, accuracy: 0.0001)
        XCTAssertEqual(usage.memoryBytes, 150)
        XCTAssertEqual(usage.processCount, 2)
    }
}

final class UsageBarLayoutTests: XCTestCase {
    private func segment(_ id: String, _ fraction: Double, shade: Int?) -> UsageSegment {
        UsageSegment(id: id, name: id, fraction: fraction, amount: "", explanation: "", shade: shade)
    }

    func testSpansFollowTheFractionsAndFillTheBar() {
        let segments = [segment("a", 0.25, shade: 0), segment("b", 0.25, shade: 1), segment("free", 0.5, shade: nil)]

        let spans = UsageBarLayout.spans(for: segments, width: 200)

        XCTAssertEqual(spans.map(\.start), [0, 50, 100])
        XCTAssertEqual(spans.map(\.end), [50, 100, 200])
    }

    func testASliverIsWidenedAndTheWidestSegmentPaysForIt() {
        let segments = [segment("sliver", 0.001, shade: 0), segment("big", 0.6, shade: 1), segment("free", 0.399, shade: nil)]

        let spans = UsageBarLayout.spans(for: segments, width: 200, minimum: 5)

        XCTAssertEqual(spans[0].width, 5, accuracy: 0.001)
        XCTAssertEqual(spans[1].width, 120 - 4.8, accuracy: 0.001)
        XCTAssertEqual(spans.last!.end, 200, accuracy: 0.001)
    }

    func testAnEmptySegmentStaysEmpty() {
        let segments = [segment("none", 0, shade: 0), segment("free", 1, shade: nil)]

        let spans = UsageBarLayout.spans(for: segments, width: 100)

        XCTAssertEqual(spans[0].width, 0)
        XCTAssertEqual(UsageBarLayout.segment(at: 0, spans: spans, segments: segments)?.id, "free")
    }

    func testHoverFindsTheSegmentUnderThePointer() {
        let segments = [segment("a", 0.3, shade: 0), segment("free", 0.7, shade: nil)]
        let spans = UsageBarLayout.spans(for: segments, width: 100)

        XCTAssertEqual(UsageBarLayout.segment(at: 10, spans: spans, segments: segments)?.id, "a")
        XCTAssertEqual(UsageBarLayout.segment(at: 80, spans: spans, segments: segments)?.id, "free")
        XCTAssertNil(UsageBarLayout.segment(at: 100, spans: spans, segments: segments))
    }

    func testShadesClampToThePalette() {
        XCTAssertEqual(UsageBarLayout.opacity(forShade: 0), Theme.Usage.shadeOpacities.first)
        XCTAssertEqual(UsageBarLayout.opacity(forShade: 99), Theme.Usage.shadeOpacities.last)
    }
}

@MainActor
final class SystemUsageMonitorTests: XCTestCase {
    private func makeMonitor(_ reader: SteeredReader) -> (SystemUsageMonitor, ActivityLog) {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "OvertureTests-\(UUID().uuidString)")!)
        let activity = ActivityLog()
        let coordinator = ScanCoordinator(scanner: NoScanner(), settings: settings, activity: activity, currentUser: "dylan")
        return (SystemUsageMonitor(reader: reader, coordinator: coordinator, activity: activity), activity)
    }

    func testMemoryShowsAtOnceAndCPUAfterASecondReading() {
        let reader = SteeredReader()
        let (monitor, _) = makeMonitor(reader)

        monitor.sample()
        XCTAssertNotNil(monitor.memory)
        XCTAssertNil(monitor.cpu, "One tick reading cannot say how busy the CPU is")

        reader.ticks = CPUTicks(user: 30, system: 10, idle: 60, nice: 0)
        monitor.sample()
        XCTAssertEqual(monitor.cpu?.summary, "40%")
    }

    func testAFailedReadIsShownNotSwallowed() {
        let reader = SteeredReader()
        reader.failure = SystemStatsError.machCall("host_statistics64", KERN_FAILURE)
        let (monitor, _) = makeMonitor(reader)

        monitor.sample()

        XCTAssertNotNil(monitor.errorMessage)
        reader.failure = nil
        monitor.sample()
        XCTAssertNil(monitor.errorMessage)
    }

    func testMemoryPressureAlertsOnceUntilItEases() {
        let reader = SteeredReader()
        let (monitor, activity) = makeMonitor(reader)
        var alerts: [AlertKind] = []
        activity.alertHandler = { _, kind in alerts.append(kind) }

        monitor.sample()
        reader.pressure = .warning
        monitor.sample()
        reader.pressure = .critical
        monitor.sample()
        XCTAssertEqual(alerts, [.memoryPressure], "Warning then critical is one spell of pressure")

        reader.pressure = .normal
        monitor.sample()
        reader.pressure = .critical
        monitor.sample()
        XCTAssertEqual(alerts, [.memoryPressure, .memoryPressure])
    }
}

/// This Mac's real counters, read through the same code the popover uses.
final class LiveSystemStatsTests: XCTestCase {
    func testThisMacsCountersAreSane() throws {
        let reader = MachSystemStatsReader()

        let memory = try reader.memory()
        XCTAssertEqual(memory.total, ProcessInfo.processInfo.physicalMemory)
        XCTAssertGreaterThan(memory.app, 0)
        XCTAssertGreaterThan(memory.wired, 0)
        XCTAssertLessThanOrEqual(memory.used + memory.cached, memory.total + memory.total / 20,
                                 "The parts should not add up to much more than the whole")

        let first = try reader.cpuTicks()
        // Some real work, so the second reading is guaranteed to have moved on.
        var sink = 0.0
        for index in 0..<2_000_000 { sink += sqrt(Double(index)) }
        XCTAssertGreaterThan(sink, 0)
        Thread.sleep(forTimeInterval: 0.2)
        let second = try reader.cpuTicks()
        let reading = try XCTUnwrap(second.usage(since: first))
        XCTAssertGreaterThan(reading.busy, 0)
        XCTAssertLessThanOrEqual(reading.busy, 1)

        XCTAssertNotNil(reader.memoryPressure(), "The kernel reports a pressure level without root")
    }
}

final class ProcessUsageTests: XCTestCase {
    private func process(_ pid: Int32, group: Int32, cpu: Double, memory: UInt64, name: String = "node") -> SystemProcess {
        SystemProcess(pid: pid, parentPID: 1, user: "dylan", cpuPercent: cpu, residentMemoryBytes: memory,
                      uptime: 10, executablePath: "/usr/local/bin/\(name)", commandLine: "\(name) server.js", processGroup: group)
    }

    func testRowsAreTaggedWithTheSegmentTheyFillAndNamedAfterTheirProject() {
        let server = process(100, group: 90, cpu: 40, memory: 100)
        let worker = process(101, group: 90, cpu: 20, memory: 50)
        let chrome = process(200, group: 200, cpu: 80, memory: 900, name: "Chrome")
        let project = ProjectLocation(root: "/Users/dylan/Mint-Theory", workingDirectory: "/Users/dylan/Mint-Theory", marker: "package.json")
        let service = DevService(port: 3000, networkProtocol: .tcp, addresses: ["127.0.0.1"], pid: 100,
                                 fallbackProcessName: "node", process: server, framework: nil, project: project)

        let rows = ProcessUsage.rows(processes: [server, worker, chrome], services: [service], coreCount: 4)
        let byPID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })

        XCTAssertEqual(byPID[100]?.owner, .projects)
        XCTAssertEqual(byPID[101]?.owner, .projects, "A worker in the service's group counts toward it")
        XCTAssertEqual(byPID[101]?.projectName, service.displayName)
        XCTAssertEqual(byPID[200]?.owner, .other)
        XCTAssertEqual(byPID[200]?.machineCPU ?? 0, 0.20, accuracy: 0.0001, "80% of one core on four cores is 20% of the Mac")

        // The page's project rows and the bar's project share are the same processes.
        let projectCPU = rows.filter { $0.owner == .projects }.reduce(0) { $0 + $1.process.cpuPercent }
        XCTAssertEqual(projectCPU, SystemUsageMonitor.projectUsage(of: [service], in: [server, worker, chrome]).cpuPercent)
    }

    func testOwnerIDsMatchTheBarSegments() {
        let segments = UsageBreakdown.memory(MemoryReading(total: 10, app: 5, wired: 1, compressed: 1, cached: 1), projectBytes: 1).segments
        for owner in UsageOwner.allCases {
            XCTAssertEqual(segments.first { $0.id == owner.rawValue }?.shade, owner.shade)
        }
    }

    func testSortFilterAndSearch() {
        let rows = [
            ProcessUsageRow(process: process(1, group: 1, cpu: 10, memory: 500), owner: .other, projectName: nil, machineCPU: 0.10),
            ProcessUsageRow(process: process(2, group: 2, cpu: 30, memory: 100), owner: .projects, projectName: "Mint Theory", machineCPU: 0.30),
            ProcessUsageRow(process: process(3, group: 3, cpu: 30, memory: 300, name: "postgres"), owner: .other, projectName: nil, machineCPU: 0.30),
        ]

        XCTAssertEqual(ProcessUsage.visible(rows, owner: nil, query: "", sort: .cpu).map(\.id), [3, 2, 1],
                       "Equal CPU falls back to memory")
        XCTAssertEqual(ProcessUsage.visible(rows, owner: nil, query: "", sort: .memory).map(\.id), [1, 3, 2])
        XCTAssertEqual(ProcessUsage.visible(rows, owner: .projects, query: "", sort: .cpu).map(\.id), [2])
        XCTAssertEqual(ProcessUsage.visible(rows, owner: nil, query: "mint", sort: .cpu).map(\.id), [2])
        XCTAssertEqual(ProcessUsage.visible(rows, owner: nil, query: "POSTGRES", sort: .cpu).map(\.id), [3])
        XCTAssertEqual(ProcessUsage.visible(rows, owner: nil, query: "1", sort: .cpu).map(\.id), [1], "A bare number matches a pid exactly")
    }
}
