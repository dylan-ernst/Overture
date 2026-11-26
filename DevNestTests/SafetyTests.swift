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
    private func service(
        port: Int,
        framework: DetectedFramework? = nil,
        user: String = "dylan",
        path: String = "/usr/local/bin/node",
        name: String? = nil
    ) -> DevService {
        DevService(
            port: port,
            networkProtocol: .tcp,
            addresses: ["127.0.0.1"],
            pid: 10,
            fallbackProcessName: name ?? "node",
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

    private func isShown(_ service: DevService) -> Bool {
        ServiceFilter.isDeveloperService(service, currentUser: "dylan")
    }

    // Cases taken from what is actually listening on a real Mac.

    func testHidesOneDriveSyncService() {
        let oneDrive = service(
            port: 42050,
            path: "/Applications/OneDrive.app/Contents/OneDrive Sync Service.app/Contents/MacOS/OneDrive Sync Service"
        )
        XCTAssertFalse(isShown(oneDrive), "A GUI sync agent is not development work")
    }

    func testHidesControlCenterOnTheAirPlayPorts() {
        for port in [5000, 7000] {
            let controlCenter = service(
                port: port,
                path: "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"
            )
            XCTAssertFalse(isShown(controlCenter), "Control Center on port \(port) is macOS, not a service")
        }
    }

    func testHidesBareBackgroundAgents() {
        XCTAssertFalse(isShown(service(port: 56796, path: "/usr/libexec/rapportd", name: "rapportd")))
    }

    func testShowsHomebrewServices() {
        let postgres = service(
            port: 5432,
            framework: .postgres,
            path: "/opt/homebrew/opt/postgresql@15/bin/postgres"
        )
        XCTAssertTrue(isShown(postgres))
    }

    func testShowsAnUnrecognizedToolFromTheUsersOwnToolchain() {
        let tool = service(port: 8787, path: "/opt/homebrew/bin/some-new-server", name: "some-new-server")
        XCTAssertTrue(isShown(tool), "A Homebrew binary is the user's own toolchain even when unrecognized")
    }

    func testToolchainPathBeatsTheAppBundleRule() {
        let inBundle = service(
            port: 3000,
            path: "/Applications/MyEditor.app/Contents/Resources/app/node_modules/.bin/server",
            name: "server"
        )
        XCTAssertTrue(isShown(inBundle), "A project server inside a bundle path is still a dev server")
    }

    func testPrivilegedPortsAreHiddenUnlessRecognized() {
        XCTAssertFalse(isShown(service(port: 88)))
        XCTAssertTrue(isShown(service(port: 5432, framework: .postgres)))
    }

    func testAnotherUsersServiceIsNotMine() {
        XCTAssertFalse(isShown(service(port: 8000, user: "root")))
    }

    func testAPortWithNoReadableProcessIsHidden() {
        let unreadable = DevService(
            port: 9000,
            networkProtocol: .tcp,
            addresses: ["*"],
            pid: 5,
            fallbackProcessName: "mystery",
            process: nil,
            framework: nil
        )
        XCTAssertFalse(isShown(unreadable))
    }

    func testSearchMatchesPortAndName() {
        let vite = service(port: 5173, framework: .vite)
        XCTAssertTrue(ServiceFilter.matches(vite, query: "5173"))
        XCTAssertTrue(ServiceFilter.matches(vite, query: "vite"))
        XCTAssertFalse(ServiceFilter.matches(vite, query: "postgres"))
    }
}
