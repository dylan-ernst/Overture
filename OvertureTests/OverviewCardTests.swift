import XCTest
@testable import Overture

/// The overview grid: which cards exist, what they are called, and that a card keeps its
/// identity across scans so its expansion is never reset by new numbers.
final class OverviewCardTests: XCTestCase {
    private let revu = "/Users/dylan/Projects/RevuStudy"

    private func live(
        port: Int,
        pid: Int32? = nil,
        root: String? = nil,
        framework: DetectedFramework? = nil,
        cpu: Double = 0
    ) -> DevService {
        let pid = pid ?? Int32(port)
        return DevService(
            port: port,
            networkProtocol: .tcp,
            addresses: ["127.0.0.1"],
            pid: pid,
            fallbackProcessName: "node",
            process: SystemProcess(
                pid: pid, parentPID: 400, user: "dylan", cpuPercent: cpu,
                residentMemoryBytes: 1024, uptime: 60,
                executablePath: "/usr/local/bin/node", commandLine: "node"
            ),
            framework: framework,
            project: root.map { ProjectLocation(root: $0, workingDirectory: $0, marker: "package.json") }
        )
    }

    private func workspace(_ services: [WorkspaceSummary.Service], name: String = "RevuStudy") -> WorkspaceSummary {
        WorkspaceSummary(id: revu, name: name, directory: revu, symbolName: "hammer", tone: .orange, services: services)
    }

    private func service(_ name: String, port: Int?, id: UUID = UUID()) -> WorkspaceSummary.Service {
        WorkspaceSummary.Service(id: id, name: name, expectedPort: port, state: nil)
    }

    private func cards(workspaces: [WorkspaceSummary] = [], live: [DevService]) -> [OverviewCard] {
        OverviewCards.cards(from: ServiceGrouping.groups(workspaces: workspaces, live: live))
    }

    func testARunningProjectIsNamedAfterItsProjectWithItsFrameworkBeside() {
        let result = cards(live: [live(port: 5173, root: "/Users/dylan/Mint-Theory", framework: .vite)])

        XCTAssertEqual(result.map(\.title), ["Mint Theory"])
        XCTAssertEqual(result[0].detail, "Vite")
        XCTAssertEqual(result[0].port, 5173)
        XCTAssertEqual(result[0].status, .running)
        XCTAssertFalse(result[0].canStart, "Overture has no command for a process it did not configure.")
    }

    /// The point of a stable id: a restart on the same port is the same card.
    func testACardKeepsItsIdWhenTheServerRestartsUnderANewPid() {
        let before = cards(live: [live(port: 3000, pid: 100, root: "/Users/dylan/App")])
        let after = cards(live: [live(port: 3000, pid: 200, root: "/Users/dylan/App")])

        XCTAssertEqual(before.map(\.id), after.map(\.id))
    }

    func testTwoProcessesOnOnePortStillGetDistinctIds() {
        let result = cards(live: [live(port: 3000, pid: 100), live(port: 3000, pid: 200)])

        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(Set(result.map(\.id)).count, 2)
    }

    func testAStoppedWorkspaceServiceStaysOnTheGridAndCanStart() {
        let id = UUID()
        let result = cards(workspaces: [workspace([service("Dev server", port: 5173, id: id)])], live: [])

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].status, .stopped)
        XCTAssertTrue(result[0].canStart)
        XCTAssertEqual(result[0].workspaceServiceID, id)
        XCTAssertEqual(result[0].id, "service:\(id.uuidString)")
        XCTAssertEqual(result[0].symbolName, "hammer", "A stopped service falls back to its workspace's icon.")
    }

    /// One service is the workspace; several are told apart by their own names.
    func testAWorkspaceWithOneServiceTakesTheWorkspaceName() {
        let single = cards(workspaces: [workspace([service("Dev server", port: 5173)])], live: [])
        XCTAssertEqual(single.map(\.title), ["RevuStudy"])
        XCTAssertEqual(single[0].detail, "Dev server")

        let several = cards(
            workspaces: [workspace([service("RevuStudy Web", port: 3000), service("RevuStudy API", port: 8080)])],
            live: [live(port: 8080, root: revu, framework: .springBoot)]
        )
        XCTAssertEqual(several.map(\.title), ["RevuStudy Web", "RevuStudy API"])
        XCTAssertEqual(several[1].detail, "Spring Boot", "A running service shows what it really is.")
        XCTAssertEqual(several[0].detail, "RevuStudy")
    }

    func testEveryListeningProcessAppearsExactlyOnce() {
        let processes = [
            live(port: 5173, root: revu),
            live(port: 3000, root: "/Users/dylan/Lift"),
            live(port: 5432, framework: .postgres),
        ]
        let result = cards(workspaces: [workspace([service("Web", port: 5173)])], live: processes)

        XCTAssertEqual(result.compactMap(\.live?.port).sorted(), [3000, 5173, 5432])
    }

    func testTheFilterSplitsRunningFromStopped() {
        let result = cards(
            workspaces: [workspace([service("Web", port: 5173), service("API", port: 8080)])],
            live: [live(port: 5173, root: revu)]
        )

        XCTAssertEqual(result.filter(ServiceStatusFilter.all.includes).count, 2)
        XCTAssertEqual(result.filter(ServiceStatusFilter.running.includes).map(\.title), ["Web"])
        XCTAssertEqual(result.filter(ServiceStatusFilter.stopped.includes).map(\.title), ["API"])
    }

    func testAWorkspaceCardWearsTheWorkspaceFavicon() {
        let icon = URL(fileURLWithPath: "/Users/dylan/Projects/RevuStudy/public/favicon.svg")
        var summary = workspace([service("Web", port: 5173)])
        summary.faviconURL = icon

        let result = OverviewCards.cards(
            from: ServiceGrouping.groups(workspaces: [summary], live: [live(port: 5173, root: revu)])
        ) { _ in XCTFail("A workspace already chose its icon."); return nil }

        XCTAssertEqual(result.map(\.faviconURL), [icon])
    }

    func testAProjectOutsideAWorkspaceLooksUpItsOwnFavicon() {
        let root = "/Users/dylan/Mint-Theory"
        let icon = URL(fileURLWithPath: root + "/content/favicon.png")
        let result = OverviewCards.cards(
            from: ServiceGrouping.groups(workspaces: [], live: [live(port: 5173, root: root), live(port: 5432)])
        ) { $0 == root ? icon : nil }

        XCTAssertEqual(result.first { $0.port == 5173 }?.faviconURL, icon)
        XCTAssertNil(result.first { $0.port == 5432 }?.faviconURL, "A service with no project has no favicon.")
    }

    func testTheStatusLineSaysHowLongItHasRun() {
        let result = cards(live: [live(port: 3000, root: "/Users/dylan/App")])
        XCTAssertEqual(result[0].statusDescription, "Running for 1m")
    }
}

/// The sparkline data: real readings, bounded, and forgotten when the process goes.
final class CPUHistoryTests: XCTestCase {
    private func service(port: Int, cpu: Double) -> DevService {
        DevService(
            port: port, networkProtocol: .tcp, addresses: ["127.0.0.1"], pid: Int32(port),
            fallbackProcessName: "node",
            process: SystemProcess(
                pid: Int32(port), parentPID: 1, user: "dylan", cpuPercent: cpu,
                residentMemoryBytes: 0, uptime: 1, executablePath: "/usr/local/bin/node", commandLine: "node"
            ),
            framework: nil, project: nil
        )
    }

    func testReadingsAreKeptOldestFirst() {
        var history = CPUHistory()
        for cpu in [1.0, 2.0, 3.0] {
            history.record([service(port: 3000, cpu: cpu)])
        }
        XCTAssertEqual(history.values(for: service(port: 3000, cpu: 0).id), [1, 2, 3])
    }

    func testTheLineNeverGrowsPastItsCapacity() {
        var history = CPUHistory(capacity: 4)
        for cpu in 1 ... 10 {
            history.record([service(port: 3000, cpu: Double(cpu))])
        }
        XCTAssertEqual(history.values(for: service(port: 3000, cpu: 0).id), [7, 8, 9, 10])
    }

    func testAServiceThatStopsListeningIsForgotten() {
        var history = CPUHistory()
        history.record([service(port: 3000, cpu: 1), service(port: 4000, cpu: 2)])
        history.record([service(port: 4000, cpu: 3)])

        XCTAssertEqual(history.values(for: service(port: 3000, cpu: 0).id), [])
        XCTAssertEqual(history.values(for: service(port: 4000, cpu: 0).id), [2, 3])
        XCTAssertEqual(history.samples.count, 1)
    }

    @MainActor
    func testTheCoordinatorRecordsEveryScan() async {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "OvertureTests-\(UUID().uuidString)")!)
        let snapshot = SystemSnapshot(
            services: [service(port: 3000, cpu: 4)], processes: [], conflicts: [], capturedAt: Date()
        )
        let coordinator = ScanCoordinator(
            scanner: OneReadingScanner(snapshot: snapshot),
            settings: settings,
            activity: ActivityLog(),
            currentUser: "dylan"
        )

        await coordinator.refresh()
        await coordinator.refresh()

        XCTAssertEqual(coordinator.cpuHistory.values(for: service(port: 3000, cpu: 0).id), [4, 4])
    }
}

private struct OneReadingScanner: SystemScanning {
    let snapshot: SystemSnapshot
    func scan() async throws -> SystemSnapshot { snapshot }
}

/// One column on a narrow pane, two at the default window, three on a wide one.
final class ServiceCardGridTests: XCTestCase {
    private func columns(_ width: CGFloat) -> Int {
        ServiceCardGrid.columnCount(
            for: width,
            minimum: Theme.Overview.minimumColumnWidth,
            spacing: Theme.Overview.gridSpacing,
            maximum: Theme.Overview.maximumColumns
        )
    }

    func testTheDefaultWindowGetsTwoColumns() {
        // 1020 wide, minus the 196pt sidebar and its divider, minus the page padding.
        XCTAssertEqual(columns(1020 - 197 - 2 * Theme.Overview.pagePadding), 2)
        // The narrowest the window goes with the sidebar showing.
        XCTAssertEqual(columns(900 - 197 - 2 * Theme.Overview.pagePadding), 2)
    }

    func testANarrowPaneGetsOneColumn() {
        XCTAssertEqual(columns(560), 1)
    }

    func testAWidePaneStopsAtThree() {
        XCTAssertEqual(columns(1000), 3)
        XCTAssertEqual(columns(4000), 3)
    }

    func testANonsenseWidthIsOneColumnRatherThanACrash() {
        XCTAssertEqual(columns(0), 1)
        XCTAssertEqual(columns(.infinity), 1)
        XCTAssertEqual(columns(-50), 1)
    }
}
