import XCTest
@testable import DevNest

final class CriticalProcessGuardTests: XCTestCase {
    private let guardrail = CriticalProcessGuard(currentUser: "dylan", ownPID: 999)

    private func make(
        pid: Int32 = 5000,
        user: String = "dylan",
        path: String = "/usr/local/bin/node"
    ) -> SystemProcess {
        SystemProcess(
            pid: pid,
            parentPID: 1,
            user: user,
            cpuPercent: 0,
            residentMemoryBytes: 0,
            uptime: 0,
            executablePath: path,
            commandLine: path
        )
    }

    func testAllowsAnOrdinaryUserProcess() {
        XCTAssertTrue(guardrail.verdict(for: make()).isAllowed)
    }

    func testBlocksLaunchdAndLowPIDs() {
        XCTAssertFalse(guardrail.verdict(for: make(pid: 1, path: "/sbin/launchd")).isAllowed)
    }

    func testBlocksDevNestItself() {
        XCTAssertFalse(guardrail.verdict(for: make(pid: 999)).isAllowed)
    }

    func testBlocksAnotherUsersProcess() {
        XCTAssertFalse(guardrail.verdict(for: make(user: "root")).isAllowed)
    }

    func testBlocksSystemPathsAndNames() {
        XCTAssertFalse(guardrail.verdict(for: make(path: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock")).isAllowed)
        XCTAssertFalse(guardrail.verdict(for: make(path: "/usr/sbin/securityd")).isAllowed)
        XCTAssertFalse(guardrail.verdict(for: make(path: "/opt/homebrew/bin/WindowServer")).isAllowed)
    }
}

final class ServiceFilterTests: XCTestCase {
    private func service(port: Int, framework: DetectedFramework?, user: String = "dylan", path: String = "/usr/local/bin/node") -> DevService {
        DevService(
            port: port,
            networkProtocol: .tcp,
            addresses: ["127.0.0.1"],
            pid: 10,
            fallbackProcessName: "node",
            process: SystemProcess(
                pid: 10,
                parentPID: 1,
                user: user,
                cpuPercent: 0,
                residentMemoryBytes: 0,
                uptime: 0,
                executablePath: path,
                commandLine: path
            ),
            framework: framework
        )
    }

    func testPrivilegedPortsAreHiddenUnlessRecognized() {
        XCTAssertFalse(ServiceFilter.isDeveloperService(service(port: 88, framework: nil), currentUser: "dylan"))
        XCTAssertTrue(ServiceFilter.isDeveloperService(service(port: 5432, framework: .postgres), currentUser: "dylan"))
    }

    func testAnotherUsersServiceIsNotMine() {
        XCTAssertFalse(ServiceFilter.isDeveloperService(service(port: 8000, framework: nil, user: "root"), currentUser: "dylan"))
    }

    func testSearchMatchesPortAndName() {
        let vite = service(port: 5173, framework: .vite)
        XCTAssertTrue(ServiceFilter.matches(vite, query: "5173"))
        XCTAssertTrue(ServiceFilter.matches(vite, query: "vite"))
        XCTAssertFalse(ServiceFilter.matches(vite, query: "postgres"))
    }
}
