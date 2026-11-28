import XCTest
@testable import Overture

private struct StubPortScanner: PortScanning {
    let ports: [ListeningPort]
    func listeningPorts() async throws -> [ListeningPort] { ports }
}

private struct StubProcessInspector: ProcessInspecting {
    let processes: [Int32: SystemProcess]
    func runningProcesses() async throws -> [Int32: SystemProcess] { processes }
}

private struct StubDirectoryReader: WorkingDirectoryReading {
    var directories: [Int32: String] = [:]
    var error: Error?

    func workingDirectories(for pids: [Int32]) async throws -> [Int32: String] {
        if let error { throw error }
        return directories.filter { pids.contains($0.key) }
    }
}

/// Answers for a fixed set of paths, so resolver rules are tested without touching disk.
private struct StubPathChecker: PathExistenceChecking {
    let present: Set<String>
    func exists(_ path: String) -> Bool { present.contains(path) }
}

final class SystemScannerTests: XCTestCase {
    private func process(pid: Int32, path: String, commandLine: String) -> SystemProcess {
        SystemProcess(
            pid: pid,
            parentPID: 1,
            user: "dylan",
            cpuPercent: 3,
            residentMemoryBytes: 50 * 1024 * 1024,
            uptime: 120,
            executablePath: path,
            commandLine: commandLine
        )
    }

    func testOneProcessOnTwoAddressesIsOneService() async throws {
        let ports = [
            ListeningPort(port: 5173, address: "127.0.0.1", networkProtocol: .tcp, pid: 10, processName: "node"),
            ListeningPort(port: 5173, address: "::1", networkProtocol: .tcp, pid: 10, processName: "node"),
        ]
        let scanner = SystemScanner(
            portScanner: StubPortScanner(ports: ports),
            processInspector: StubProcessInspector(processes: [
                10: process(pid: 10, path: "/usr/local/bin/node", commandLine: "/usr/local/bin/node node_modules/.bin/vite"),
            ]),
            detector: FrameworkDetector(),
            directoryReader: StubDirectoryReader(),
            projectResolver: ProjectResolver(checker: StubPathChecker(present: []))
        )

        let snapshot = try await scanner.scan()

        XCTAssertEqual(snapshot.services.count, 1)
        XCTAssertEqual(snapshot.services[0].addresses, ["127.0.0.1", "::1"])
        XCTAssertEqual(snapshot.services[0].framework, .vite)
        XCTAssertTrue(snapshot.conflicts.isEmpty)
    }

    func testTwoProcessesOnOnePortIsAConflict() async throws {
        let ports = [
            ListeningPort(port: 3000, address: "127.0.0.1", networkProtocol: .tcp, pid: 10, processName: "node"),
            ListeningPort(port: 3000, address: "*", networkProtocol: .tcp, pid: 11, processName: "python3"),
        ]
        let scanner = SystemScanner(
            portScanner: StubPortScanner(ports: ports),
            processInspector: StubProcessInspector(processes: [
                10: process(pid: 10, path: "/usr/local/bin/node", commandLine: "/usr/local/bin/node server.js"),
                11: process(pid: 11, path: "/usr/bin/python3", commandLine: "/usr/bin/python3 -m http.server 3000"),
            ]),
            detector: FrameworkDetector(),
            directoryReader: StubDirectoryReader(),
            projectResolver: ProjectResolver(checker: StubPathChecker(present: []))
        )

        let snapshot = try await scanner.scan()

        XCTAssertEqual(snapshot.conflicts.count, 1)
        XCTAssertEqual(snapshot.conflicts[0].port, 3000)
        XCTAssertEqual(snapshot.conflicts[0].services.count, 2)
    }

    func testAPortWithNoVisibleProcessStillShowsTheLsofName() async throws {
        let scanner = SystemScanner(
            portScanner: StubPortScanner(ports: [
                ListeningPort(port: 7000, address: "*", networkProtocol: .tcp, pid: 77, processName: "ControlCenter"),
            ]),
            processInspector: StubProcessInspector(processes: [:]),
            detector: FrameworkDetector(),
            directoryReader: StubDirectoryReader(),
            projectResolver: ProjectResolver(checker: StubPathChecker(present: []))
        )

        let snapshot = try await scanner.scan()

        XCTAssertEqual(snapshot.services.first?.displayName, "ControlCenter")
        XCTAssertNil(snapshot.services.first?.process)
    }

    func testWorkingDirectoryBecomesTheProjectNameAndPath() async throws {
        let root = "/Users/dylan/Desktop/Developer/Experiments/Mint-Theory"
        let scanner = SystemScanner(
            portScanner: StubPortScanner(ports: [
                ListeningPort(port: 5173, address: "127.0.0.1", networkProtocol: .tcp, pid: 10, processName: "node"),
            ]),
            processInspector: StubProcessInspector(processes: [
                10: process(pid: 10, path: "/usr/local/bin/node", commandLine: "/usr/local/bin/node node_modules/.bin/vite"),
            ]),
            detector: FrameworkDetector(),
            directoryReader: StubDirectoryReader(directories: [10: root]),
            projectResolver: ProjectResolver(
                checker: StubPathChecker(present: [root + "/package.json"]),
                homeDirectory: "/Users/dylan"
            )
        )

        let snapshot = try await scanner.scan()
        let service = try XCTUnwrap(snapshot.services.first)

        XCTAssertEqual(service.displayName, "Mint Theory", "The row should be named after the project folder")
        XCTAssertEqual(service.project?.root, root)
        XCTAssertEqual(service.project?.marker, "package.json")
        XCTAssertEqual(service.technologyName, "Vite", "Naming the project must not lose the framework")
        XCTAssertFalse(service.project?.isServingFromSubfolder ?? true)
    }

    /// The case that broke the naive version: a server started from `dist` reports `dist`
    /// as its working directory, which would have named the row "Dist".
    func testServerStartedFromASubfolderStillNamesTheProject() async throws {
        let root = "/Users/dylan/Sites/Mint-Theory"
        let scanner = SystemScanner(
            portScanner: StubPortScanner(ports: [
                ListeningPort(port: 8000, address: "127.0.0.1", networkProtocol: .tcp, pid: 20, processName: "python3"),
            ]),
            processInspector: StubProcessInspector(processes: [
                20: process(pid: 20, path: "/usr/bin/python3", commandLine: "/usr/bin/python3 -m http.server 8000"),
            ]),
            detector: FrameworkDetector(),
            directoryReader: StubDirectoryReader(directories: [20: root + "/dist"]),
            projectResolver: ProjectResolver(
                checker: StubPathChecker(present: [root + "/package.json"]),
                homeDirectory: "/Users/dylan"
            )
        )

        let snapshot = try await scanner.scan()
        let service = try XCTUnwrap(snapshot.services.first)

        XCTAssertEqual(service.displayName, "Mint Theory")
        XCTAssertEqual(service.project?.root, root)
        XCTAssertEqual(service.project?.subfolderPath, "dist")
        XCTAssertTrue(service.project?.isServingFromSubfolder ?? false)
    }

    func testAFailingDirectoryReaderCostsOnlyTheProjectName() async throws {
        struct Boom: Error {}
        let scanner = SystemScanner(
            portScanner: StubPortScanner(ports: [
                ListeningPort(port: 5173, address: "127.0.0.1", networkProtocol: .tcp, pid: 10, processName: "node"),
            ]),
            processInspector: StubProcessInspector(processes: [
                10: process(pid: 10, path: "/usr/local/bin/node", commandLine: "/usr/local/bin/node node_modules/.bin/vite"),
            ]),
            detector: FrameworkDetector(),
            directoryReader: StubDirectoryReader(error: Boom()),
            projectResolver: ProjectResolver(checker: StubPathChecker(present: []))
        )

        let snapshot = try await scanner.scan()

        XCTAssertEqual(snapshot.services.count, 1, "A working directory failure must not fail the scan")
        XCTAssertNil(snapshot.services[0].project)
        XCTAssertEqual(snapshot.services[0].displayName, "Vite", "Without a project the framework still names the row")
    }
}
