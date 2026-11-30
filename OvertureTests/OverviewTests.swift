import XCTest
@testable import Overture

/// A scanner that hands back one fixed reading, or refuses, so the overview's own states
/// can be driven without touching the machine.
private struct FixedScanner: SystemScanning {
    enum Failure: LocalizedError {
        case refused

        var errorDescription: String? { "lsof refused to run" }
    }

    let snapshot: SystemSnapshot?

    func scan() async throws -> SystemSnapshot {
        guard let snapshot else { throw Failure.refused }
        return snapshot
    }
}

/// What the overview states about the machine, and what it refuses to state yet.
@MainActor
final class OverviewStateTests: XCTestCase {
    private func service(
        port: Int,
        user: String = "dylan",
        framework: DetectedFramework? = nil,
        projectRoot: String? = nil
    ) -> DevService {
        DevService(
            port: port,
            networkProtocol: .tcp,
            addresses: ["127.0.0.1"],
            pid: Int32(port),
            fallbackProcessName: "node",
            process: SystemProcess(
                pid: Int32(port),
                parentPID: 400,
                user: user,
                cpuPercent: 12,
                residentMemoryBytes: 64 * 1024 * 1024,
                uptime: 90,
                executablePath: "/usr/local/bin/node",
                commandLine: "node server.js"
            ),
            framework: framework,
            project: projectRoot.map {
                ProjectLocation(root: $0, workingDirectory: $0, marker: "package.json")
            }
        )
    }

    private func snapshot(_ services: [DevService]) -> SystemSnapshot {
        SystemSnapshot(
            services: services,
            processes: services.compactMap(\.process),
            conflicts: [],
            capturedAt: Date()
        )
    }

    private func makeOverview(
        scanner: SystemScanning,
        showAllPorts: Bool = false
    ) -> (OverviewViewModel, ScanCoordinator, ActivityLog) {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "OvertureTests-\(UUID().uuidString)")!)
        settings.showAllPorts = showAllPorts

        let activity = ActivityLog()
        let coordinator = ScanCoordinator(
            scanner: scanner,
            settings: settings,
            activity: activity,
            currentUser: "dylan"
        )

        let viewModel = OverviewViewModel(
            coordinator: coordinator,
            settings: settings,
            activity: activity
        )

        return (viewModel, coordinator, activity)
    }

    func testNothingIsClaimedBeforeTheFirstScan() {
        let (viewModel, _, _) = makeOverview(scanner: FixedScanner(snapshot: nil))

        XCTAssertFalse(viewModel.hasScanned)
        XCTAssertTrue(viewModel.services.isEmpty)
        XCTAssertEqual(viewModel.projectCount, 0)
    }

    func testTheReadingIsTrustedOnceASnapshotLands() async {
        let services = [
            service(port: 3000, projectRoot: "/Users/dylan/Mint-Theory"),
            service(port: 3001, projectRoot: "/Users/dylan/Mint-Theory"),
            service(port: 5432, framework: .postgres),
        ]
        let (viewModel, coordinator, _) = makeOverview(scanner: FixedScanner(snapshot: snapshot(services)))

        await coordinator.refresh()

        XCTAssertTrue(viewModel.hasScanned)
        XCTAssertEqual(viewModel.services.count, 3)
        XCTAssertEqual(viewModel.totalCPUPercent, 36)
    }

    /// Two servers out of one repository are one project, not two.
    func testOneRepositoryCountsOnceHoweverManyPortsItHolds() async {
        let services = [
            service(port: 3000, projectRoot: "/Users/dylan/Mint-Theory"),
            service(port: 3001, projectRoot: "/Users/dylan/Mint-Theory"),
            service(port: 5173, projectRoot: "/Users/dylan/Overture"),
            service(port: 5432, framework: .postgres),
        ]
        let (viewModel, coordinator, _) = makeOverview(scanner: FixedScanner(snapshot: snapshot(services)))

        await coordinator.refresh()

        XCTAssertEqual(viewModel.projectCount, 2)
    }

    func testAFailedFirstScanIsReportedAndStillClaimsNothing() async {
        let (viewModel, coordinator, _) = makeOverview(scanner: FixedScanner(snapshot: nil))

        await coordinator.refresh()

        XCTAssertEqual(viewModel.lastErrorMessage, "lsof refused to run")
        XCTAssertFalse(viewModel.hasScanned)
    }

    func testHiddenBackgroundPortsAreCountedUntilTheUserAsksForThem() async {
        let services = [
            service(port: 3000, projectRoot: "/Users/dylan/Mint-Theory"),
            service(port: 7000, user: "root"),
            service(port: 7001, user: "root"),
        ]
        let (viewModel, coordinator, _) = makeOverview(scanner: FixedScanner(snapshot: snapshot(services)))

        await coordinator.refresh()

        XCTAssertEqual(viewModel.services.count, 1)
        XCTAssertEqual(viewModel.hiddenBackgroundCount, 2)
    }

    func testNothingIsHiddenOnceEverythingIsShown() async {
        let services = [
            service(port: 3000, projectRoot: "/Users/dylan/Mint-Theory"),
            service(port: 7000, user: "root"),
        ]
        let (viewModel, coordinator, _) = makeOverview(
            scanner: FixedScanner(snapshot: snapshot(services)),
            showAllPorts: true
        )

        await coordinator.refresh()

        XCTAssertEqual(viewModel.services.count, 2)
        XCTAssertEqual(viewModel.hiddenBackgroundCount, 0)
    }

    func testTheActivityCardSaysHowManyEntriesItIsNotShowing() {
        let (viewModel, _, activity) = makeOverview(scanner: FixedScanner(snapshot: nil))

        for index in 1 ... 12 {
            activity.record(.info, "Event \(index)")
        }

        XCTAssertEqual(viewModel.events.count, OverviewViewModel.activityLimit)
        XCTAssertEqual(viewModel.olderEventCount, 12 - OverviewViewModel.activityLimit)

        viewModel.clearActivity()

        XCTAssertTrue(viewModel.events.isEmpty)
        XCTAssertEqual(viewModel.olderEventCount, 0)
    }
}
