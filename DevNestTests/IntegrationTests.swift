import XCTest
@testable import DevNest

/// Runs the real system integrations against a process this test starts and owns.
///
/// Fixtures prove the parsers understand a recorded format. Only this proves they
/// understand what this machine actually prints today.
final class LiveSystemIntegrationTests: XCTestCase {
    private var listener: Process?
    private let port = 54_321

    override func setUp() async throws {
        try XCTSkipUnless(
            FileManager.default.isExecutableFile(atPath: LsofPortScanner.executablePath),
            "lsof is not available"
        )

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        process.arguments = ["-l", "127.0.0.1", String(port)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        listener = process

        // Give the socket a moment to reach the listen state.
        try await Task.sleep(for: .milliseconds(400))
    }

    override func tearDown() async throws {
        if let listener, listener.isRunning {
            listener.terminate()
        }
        listener = nil
    }

    func testScannerFindsAListenerThisTestStarted() async throws {
        let pid = try XCTUnwrap(listener?.processIdentifier)
        let runner = SystemCommandRunner()
        let scanner = SystemScanner(
            portScanner: LsofPortScanner(runner: runner),
            processInspector: PSProcessInspector(runner: runner),
            detector: FrameworkDetector()
        )

        let snapshot = try await scanner.scan()
        let service = try XCTUnwrap(
            snapshot.services.first { $0.port == port },
            "The scanner did not find the listener on port \(port)"
        )

        XCTAssertEqual(service.pid, pid)
        XCTAssertEqual(service.networkProtocol, .tcp)
        XCTAssertEqual(service.processName, "nc")
        XCTAssertNotNil(service.process, "ps did not report the process that lsof found")
        XCTAssertTrue(
            service.process?.executablePath.hasPrefix("/") == true,
            "Every process must resolve to an absolute executable path, got \(service.process?.executablePath ?? "nothing")"
        )
        XCTAssertEqual(service.process?.user, NSUserName())
        XCTAssertGreaterThan(snapshot.processes.count, 10, "ps returned an implausibly short list")
    }

    func testNothingVisibleIsAGUIAppOrASystemDaemon() async throws {
        let runner = SystemCommandRunner()
        let scanner = SystemScanner(
            portScanner: LsofPortScanner(runner: runner),
            processInspector: PSProcessInspector(runner: runner),
            detector: FrameworkDetector()
        )

        let snapshot = try await scanner.scan()
        let visible = snapshot.services.filter { ServiceFilter.isDeveloperService($0, currentUser: NSUserName()) }

        for service in visible {
            guard let path = service.process?.executablePath else {
                XCTFail("\(service.displayName) has no readable process and should have been filtered")
                continue
            }
            if service.framework != nil { continue }
            if ServiceFilter.developerPathFragments.contains(where: { path.contains($0) }) { continue }
            XCTAssertFalse(
                ServiceFilter.isInsideAppBundle(path),
                "\(service.displayName) on port \(service.port) is a GUI app and should be hidden: \(path)"
            )
            XCTAssertFalse(path.hasPrefix("/System/"), "\(service.displayName) is a macOS process: \(path)")
        }

        // The other direction matters just as much: a listener the user started themselves
        // on a high port must survive the filter, the same way `python3 -m http.server` has to.
        XCTAssertTrue(
            visible.contains { $0.port == self.port },
            "The filter hid a listener this user started, which is over filtering"
        )
    }

    func testControllerStopsAProcessItIsAllowedToStop() async throws {
        let pid = try XCTUnwrap(listener?.processIdentifier)
        let runner = SystemCommandRunner()
        let processes = try await PSProcessInspector(runner: runner).runningProcesses()
        let target = try XCTUnwrap(processes[pid], "ps could not see the listener")

        let controller = SignalProcessController(gracePeriod: .seconds(2))
        let outcome = try await controller.terminate(target, escalate: true)

        XCTAssertTrue(outcome == .exitedGracefully || outcome == .forceKilled)
        XCTAssertFalse(controller.isRunning(pid: pid))
    }

    func testCommandRunnerReportsFailureRatherThanHanging() async throws {
        let runner = SystemCommandRunner()

        let result = try await runner.run(Command(path: "/bin/ls", arguments: ["/definitely/not/here"]))
        XCTAssertNotEqual(result.exitCode, 0)
        XCTAssertFalse(result.standardError.isEmpty, "A failing command must say why")

        do {
            _ = try await runner.run(Command(path: "/bin/sleep", arguments: ["30"], timeout: .milliseconds(300)))
            XCTFail("A command past its timeout must throw")
        } catch let error as CommandError {
            XCTAssertEqual(error, .timedOut("/bin/sleep"))
        }
    }
}
