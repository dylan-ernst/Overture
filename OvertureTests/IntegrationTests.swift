import XCTest
@testable import Overture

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
            detector: FrameworkDetector(),
            directoryReader: LsofWorkingDirectoryReader(runner: runner),
            projectResolver: ProjectResolver()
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
            detector: FrameworkDetector(),
            directoryReader: LsofWorkingDirectoryReader(runner: runner),
            projectResolver: ProjectResolver()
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
            // A bundle path is only a GUI app when nothing else says otherwise. macOS's own
            // python3 really does live inside `Python.app`, so a server running inside one
            // of the user's projects is allowed to be here.
            if service.project != nil { continue }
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

        // The project exemption must not have opened the door to actual GUI apps, which
        // have no project because their working directory is `/` or their own bundle.
        for service in visible {
            guard let path = service.process?.executablePath, ServiceFilter.isInsideAppBundle(path) else { continue }
            let project = try XCTUnwrap(
                service.project,
                "\(service.displayName) is in an app bundle and is visible without a project"
            )
            XCTAssertFalse(
                ServiceFilter.isInsideAppBundle(project.root),
                "A project root inside an app bundle is the app's own files, not the user's work"
            )
        }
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

/// Proves the project lookup against this machine, with a real listener inside a real
/// project directory that the test creates and owns.
///
/// The fixtures above prove the parser understands recorded output. Only this proves that
/// `lsof` on this machine reports a working directory for a process we started, and that
/// the resolver turns it into the right project.
final class LiveProjectLookupTests: XCTestCase {
    private var listener: Process?
    private var projectDirectory: URL?
    private let port = 54_322

    override func setUp() async throws {
        try XCTSkipUnless(
            FileManager.default.isExecutableFile(atPath: LsofWorkingDirectoryReader.executablePath),
            "lsof is not available"
        )

        // A throwaway project: a folder named like a project, with a real marker in it,
        // and a subfolder to start the server from so the climb is exercised for real.
        //
        // Deliberately not `NSTemporaryDirectory()`, which is under `/var/folders` and is
        // on the resolver's excluded list. A project has to live somewhere a project could
        // really live, or this test would be asserting against the exclusion rule.
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent("OvertureLive-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Mint-Theory", isDirectory: true)
        let servingDirectory = root.appendingPathComponent("dist", isDirectory: true)

        try FileManager.default.createDirectory(at: servingDirectory, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("package.json"))
        projectDirectory = root

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        process.arguments = ["-l", "127.0.0.1", String(port)]
        process.currentDirectoryURL = servingDirectory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        listener = process

        try await Task.sleep(for: .milliseconds(400))
    }

    override func tearDown() async throws {
        if let listener, listener.isRunning {
            listener.terminate()
            // Bounded poll rather than `waitUntilExit()`, which hung this tearDown for over
            // ten minutes once after nc had already exited.
            for _ in 0..<30 where listener.isRunning {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        listener = nil

        // The throwaway project is two levels down, so remove the unique parent.
        if let projectDirectory {
            try? FileManager.default.removeItem(at: projectDirectory.deletingLastPathComponent())
        }
        projectDirectory = nil
    }

    func testLsofReportsTheWorkingDirectoryOfAProcessWeStarted() async throws {
        let pid = try XCTUnwrap(listener?.processIdentifier)
        let expected = try XCTUnwrap(projectDirectory).appendingPathComponent("dist").path

        let directories = try await LsofWorkingDirectoryReader(runner: SystemCommandRunner())
            .workingDirectories(for: [pid])

        XCTAssertEqual(
            directories[pid].map { ProjectResolver.standardized($0) },
            ProjectResolver.standardized(expected),
            "lsof did not report the working directory this test set"
        )
    }

    func testAskingAboutNoPIDsRunsNoCommand() async throws {
        let directories = try await LsofWorkingDirectoryReader(runner: SystemCommandRunner())
            .workingDirectories(for: [])

        XCTAssertTrue(directories.isEmpty)
    }

    func testTheWholeScanNamesTheServiceAfterTheProjectFolder() async throws {
        let runner = SystemCommandRunner()
        let scanner = SystemScanner(
            portScanner: LsofPortScanner(runner: runner),
            processInspector: PSProcessInspector(runner: runner),
            detector: FrameworkDetector(),
            directoryReader: LsofWorkingDirectoryReader(runner: runner),
            projectResolver: ProjectResolver()
        )

        let snapshot = try await scanner.scan()
        let service = try XCTUnwrap(
            snapshot.services.first { $0.port == port },
            "The scanner did not find the listener on port \(port)"
        )

        let project = try XCTUnwrap(service.project, "No project was resolved for a server inside one")
        XCTAssertEqual(
            ProjectResolver.standardized(project.root),
            ProjectResolver.standardized(try XCTUnwrap(projectDirectory).path)
        )
        XCTAssertEqual(project.marker, "package.json")
        XCTAssertEqual(project.subfolderPath, "dist", "The server was started from dist, so the row should say so")
        XCTAssertEqual(service.displayName, "Mint Theory", "The row must be named after the project folder")
        XCTAssertEqual(service.technologyName, "nc", "Naming the project must not lose what is actually running")
    }
}
