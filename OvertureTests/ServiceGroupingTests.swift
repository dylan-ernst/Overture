import XCTest
@testable import Overture

/// The popover puts every listening process in exactly one card, and a workspace service
/// is only "running" when the process on its port is really it.
final class ServiceGroupingTests: XCTestCase {
    private let revu = "/Users/dylan/Projects/RevuStudy"

    private func live(port: Int, root: String? = nil, framework: DetectedFramework? = nil) -> DevService {
        DevService(
            port: port,
            networkProtocol: .tcp,
            addresses: ["127.0.0.1"],
            pid: Int32(port),
            fallbackProcessName: "node",
            process: nil,
            framework: framework,
            project: root.map { ProjectLocation(root: $0, workingDirectory: $0, marker: "package.json") }
        )
    }

    private func workspace(
        _ services: [WorkspaceSummary.Service],
        directory: String? = nil,
        name: String = "RevuStudy"
    ) -> WorkspaceSummary {
        WorkspaceSummary(
            id: directory ?? revu, name: name, directory: directory ?? revu,
            symbolName: "folder", tone: .blue, services: services
        )
    }

    private func service(_ name: String, port: Int?, state: ServiceRunner.State? = nil) -> WorkspaceSummary.Service {
        WorkspaceSummary.Service(id: UUID(), name: name, expectedPort: port, state: state)
    }

    func testAWorkspaceServiceOnItsPortFromItsFolderIsRunning() {
        let groups = ServiceGrouping.groups(
            workspaces: [workspace([service("frontend", port: 5173), service("api", port: 8080)])],
            live: [live(port: 5173, root: revu)]
        )

        XCTAssertEqual(groups.count, 1, "The live process was shown twice.")
        XCTAssertEqual(groups[0].rows.map(\.name), ["frontend", "api"])
        XCTAssertEqual(groups[0].rows.map(\.status), [.running, .stopped])
        XCTAssertEqual(groups[0].rows[0].live?.port, 5173)
        XCTAssertEqual(groups[0].rows[1].port, 8080, "A stopped service still shows the port it expects.")
    }

    func testSomeoneElseOnTheExpectedPortDoesNotMakeTheServiceRunning() {
        let groups = ServiceGrouping.groups(
            workspaces: [workspace([service("frontend", port: 3000)])],
            live: [live(port: 3000, root: "/Users/dylan/Other-App")]
        )

        XCTAssertEqual(groups.map(\.title), ["RevuStudy", "Other App"])
        XCTAssertEqual(groups[0].rows[0].status, .stopped)
        XCTAssertNil(groups[0].rows[0].live)
    }

    func testAServiceOvertureStartedClaimsItsPortWhereverItRunsFrom() {
        let running = ServiceRunner.State.running(pid: 42, startedAt: Date())
        let groups = ServiceGrouping.groups(
            workspaces: [workspace([service("frontend", port: 3000, state: running)])],
            live: [live(port: 3000, root: "\(revu)/packages/web-outside")]
        )

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].rows[0].status, .running)
    }

    func testStartedButNotYetListeningIsStarting() {
        let running = ServiceRunner.State.running(pid: 42, startedAt: Date())
        let groups = ServiceGrouping.groups(
            workspaces: [workspace([service("api", port: 8080, state: running), service("worker", port: nil, state: running)])],
            live: []
        )

        XCTAssertEqual(groups[0].rows.map(\.status), [.starting, .running])
    }

    func testAFailedExitCarriesItsLastLine() {
        let exited = ServiceRunner.State.exited(.exited(code: 1), at: Date(), lastOutput: "booting\nEADDRINUSE")
        let groups = ServiceGrouping.groups(workspaces: [workspace([service("api", port: 8080, state: exited)])], live: [])

        XCTAssertEqual(groups[0].rows[0].status, .failed("Exited with code 1: EADDRINUSE"))
    }

    func testUnconfiguredProcessesFromTheWorkspaceFolderJoinItsCard() {
        let groups = ServiceGrouping.groups(
            workspaces: [workspace([])],
            live: [live(port: 5173, root: revu, framework: .vite)]
        )

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].rows.map(\.name), ["Vite"], "A row in a project card names what runs, not the project again.")
    }

    func testTheRestGroupByProjectThenOtherLast() {
        let groups = ServiceGrouping.groups(
            workspaces: [],
            live: [
                live(port: 5432, framework: .postgres),
                live(port: 4000, root: "/Users/dylan/Zeta"),
                live(port: 3001, root: "/Users/dylan/Alpha"),
                live(port: 3000, root: "/Users/dylan/Alpha"),
            ]
        )

        XCTAssertEqual(groups.map(\.title), ["Alpha", "Zeta", "Other Services"])
        XCTAssertEqual(groups[0].rows.map(\.port), [3000, 3001])
        XCTAssertEqual(groups.flatMap(\.rows).count, 4, "Every process appears exactly once.")
    }

    // MARK: Narrowing

    private var sample: [ServiceGroup] {
        ServiceGrouping.groups(
            workspaces: [
                workspace([service("frontend", port: 5173), service("api", port: 8080)]),
                workspace([], directory: "/Users/dylan/Empty", name: "Client Portal"),
            ],
            live: [live(port: 5173, root: revu), live(port: 5432, framework: .postgres)]
        )
    }

    func testAnEmptyWorkspaceShowsUntilSomethingNarrowsTheList() {
        XCTAssertEqual(MenuBarViewModel.narrow(sample, query: "", filter: .all).map(\.title), ["RevuStudy", "Client Portal", "Other Services"])
        XCTAssertFalse(MenuBarViewModel.narrow(sample, query: "", filter: .running).map(\.title).contains("Client Portal"))
    }

    func testFiltersSplitRunningFromStoppedAndKeepTheHeaderCount() {
        let running = MenuBarViewModel.narrow(sample, query: "", filter: .running)
        XCTAssertEqual(running.flatMap(\.rows).map(\.name), ["frontend", "PostgreSQL"])
        XCTAssertEqual(running[0].serviceCount, 2, "The header count changed with the filter.")

        let stopped = MenuBarViewModel.narrow(sample, query: "", filter: .stopped)
        XCTAssertEqual(stopped.flatMap(\.rows).map(\.name), ["api"])
    }

    func testSearchMatchesRowsPortsAndGroupNames() {
        XCTAssertEqual(MenuBarViewModel.narrow(sample, query: "8080", filter: .all).flatMap(\.rows).map(\.name), ["api"])
        XCTAssertEqual(MenuBarViewModel.narrow(sample, query: "revu", filter: .all).flatMap(\.rows).count, 2)
        XCTAssertTrue(MenuBarViewModel.narrow(sample, query: "nothing-like-this", filter: .all).isEmpty)
    }

    func testHidingInactiveWorkspacesKeepsRunningAndFailedOnes() {
        let groups = ServiceGrouping.groups(
            workspaces: [
                workspace([service("frontend", port: 5173)]),
                workspace([service("web", port: 3000)], directory: "/Users/dylan/Idle", name: "Idle"),
                workspace([], directory: "/Users/dylan/Empty", name: "Client Portal"),
                workspace(
                    [service("api", port: 4000, state: .failedToStart("missing node"))],
                    directory: "/Users/dylan/Broken", name: "Broken"
                ),
            ],
            live: [live(port: 5173, root: revu), live(port: 5432, framework: .postgres)]
        )

        XCTAssertEqual(
            MenuBarViewModel.hidingInactiveWorkspaces(groups).map(\.title),
            ["RevuStudy", "Broken", "Other Services"]
        )
    }
}
