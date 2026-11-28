import XCTest
@testable import Overture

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

    func testBlocksOvertureItself() {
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
        name: String? = nil,
        project: ProjectLocation? = nil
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
            framework: framework,
            project: project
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

    /// The bug this rule fixes: macOS's own python3 really lives inside `Python.app`, so
    /// the app bundle rule hid every `python -m http.server`, Flask and Django server
    /// started with it. A resolved project is the evidence that outranks the path.
    func testSystemPythonInsideAnAppBundleShowsWhenItIsInAProject() {
        let systemPython = "/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"

        XCTAssertFalse(
            isShown(service(port: 8000, path: systemPython, name: "Python")),
            "Without a project there is nothing to distinguish it from a GUI app"
        )

        let inProject = service(
            port: 8000,
            path: systemPython,
            name: "Python",
            project: ProjectLocation(
                root: "/Users/dylan/Sites/flask-app",
                workingDirectory: "/Users/dylan/Sites/flask-app",
                marker: "requirements.txt"
            )
        )
        XCTAssertTrue(isShown(inProject), "A server inside the user's own project is development work")
        XCTAssertEqual(inProject.displayName, "Flask App")
    }

    /// A project must never override the safety rules above it.
    func testAProjectDoesNotOverrideUserOrSystemPathRules() {
        let project = ProjectLocation(
            root: "/Users/dylan/Sites/thing",
            workingDirectory: "/Users/dylan/Sites/thing",
            marker: ".git"
        )

        XCTAssertFalse(
            isShown(service(port: 8000, user: "root", project: project)),
            "Another user's process stays hidden even with a project"
        )
        XCTAssertFalse(
            isShown(service(port: 8000, path: "/usr/libexec/something", project: project)),
            "A macOS path stays hidden even with a project"
        )
        XCTAssertFalse(
            isShown(service(port: 80, project: project)),
            "A privileged port stays hidden even with a project"
        )
    }

    func testAPortWithNoReadableProcessIsHidden() {
        let unreadable = DevService(
            port: 9000,
            networkProtocol: .tcp,
            addresses: ["*"],
            pid: 5,
            fallbackProcessName: "mystery",
            process: nil,
            framework: nil,
            project: nil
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
