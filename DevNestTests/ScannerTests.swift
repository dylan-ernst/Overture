import XCTest
@testable import DevNest

private struct StubPortScanner: PortScanning {
    let ports: [ListeningPort]
    func listeningPorts() async throws -> [ListeningPort] { ports }
}

private struct StubProcessInspector: ProcessInspecting {
    let processes: [Int32: SystemProcess]
    func runningProcesses() async throws -> [Int32: SystemProcess] { processes }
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
            detector: FrameworkDetector()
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
            detector: FrameworkDetector()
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
            detector: FrameworkDetector()
        )

        let snapshot = try await scanner.scan()

        XCTAssertEqual(snapshot.services.first?.displayName, "ControlCenter")
        XCTAssertNil(snapshot.services.first?.process)
    }
}
