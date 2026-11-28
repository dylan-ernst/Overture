import XCTest
@testable import Overture

/// Reports whatever outcome it is told to, so the reporting logic can be tested without
/// signalling anything.
private struct StubController: ProcessControlling {
    let outcome: TerminationOutcome
    func terminate(_ process: SystemProcess, escalate: Bool) async throws -> TerminationOutcome { outcome }
    func isRunning(pid: Int32) -> Bool { false }
}

/// Serves a fixed set of listeners, standing in for the port scan that runs after a stop.
private struct StubPorts: PortScanning {
    let ports: [ListeningPort]
    func listeningPorts() async throws -> [ListeningPort] { ports }
}

@MainActor
final class TerminationReportingTests: XCTestCase {
    private let port = 5432

    private func service(pid: Int32 = 100, parentPID: Int32 = 500) -> DevService {
        DevService(
            port: port,
            networkProtocol: .tcp,
            addresses: ["127.0.0.1"],
            pid: pid,
            fallbackProcessName: "postgres",
            process: SystemProcess(
                pid: pid,
                parentPID: parentPID,
                user: NSUserName(),
                cpuPercent: 0,
                residentMemoryBytes: 0,
                uptime: 0,
                executablePath: "/opt/homebrew/opt/postgresql@15/bin/postgres",
                commandLine: "/opt/homebrew/opt/postgresql@15/bin/postgres -D /opt/homebrew/var/postgresql@15"
            ),
            framework: .postgres,
            project: nil
        )
    }

    private func actions(listenersAfterStop: [ListeningPort], outcome: TerminationOutcome = .exitedGracefully) -> (ServiceActions, ActivityLog) {
        let activity = ActivityLog()
        let settings = AppSettings(defaults: UserDefaults(suiteName: "OvertureTests-\(UUID().uuidString)")!)
        settings.confirmBeforeTerminating = false

        let actions = ServiceActions(
            controller: StubController(outcome: outcome),
            portScanner: StubPorts(ports: listenersAfterStop),
            settings: settings,
            activity: activity
        )
        return (actions, activity)
    }

    /// The bug: Homebrew's PostgreSQL has `KeepAlive` set, so launchd puts it back on the
    /// same port within about 0.1s. Overture killed it, saw the old pid gone, and reported
    /// "stopped" while a new pid already held port 5432.
    func testAServiceThatIsPutStraightBackIsNotReportedAsStopped() async throws {
        let (actions, activity) = actions(listenersAfterStop: [
            ListeningPort(port: port, address: "127.0.0.1", networkProtocol: .tcp, pid: 999, processName: "postgres"),
        ])

        await actions.terminate(service())

        let entry = try XCTUnwrap(activity.events.first)
        XCTAssertEqual(entry.kind, .warning, "A service that came straight back is not a success")
        XCTAssertTrue(entry.message.contains("999"), "The replacement pid belongs in the message: \(entry.message)")
        XCTAssertTrue(entry.message.contains("took port \(port) straight back"))
    }

    func testAServiceThatStaysStoppedIsReportedAsSuccess() async throws {
        let (actions, activity) = actions(listenersAfterStop: [])

        await actions.terminate(service())

        let entry = try XCTUnwrap(activity.events.first)
        XCTAssertEqual(entry.kind, .success)
        XCTAssertTrue(entry.message.contains("stopped"))
        XCTAssertFalse(entry.message.contains("straight back"))
    }

    /// The same pid still listening means the stop did not take, which is a different
    /// thing from a supervisor replacing it, and must not be read as a restart.
    func testTheSamePIDStillOnThePortIsNotCountedAsAReplacement() async throws {
        let (actions, activity) = actions(listenersAfterStop: [
            ListeningPort(port: port, address: "127.0.0.1", networkProtocol: .tcp, pid: 100, processName: "postgres"),
        ])

        await actions.terminate(service(pid: 100))

        let entry = try XCTUnwrap(activity.events.first)
        XCTAssertEqual(entry.kind, .success, "Only a different pid is evidence of a supervisor")
    }

    func testAListenerOnAnotherPortIsNotAReplacement() async throws {
        let (actions, activity) = actions(listenersAfterStop: [
            ListeningPort(port: 5173, address: "127.0.0.1", networkProtocol: .tcp, pid: 999, processName: "node"),
        ])

        await actions.terminate(service())

        XCTAssertEqual(try XCTUnwrap(activity.events.first).kind, .success)
    }

    func testAForceQuitThatComesBackSaysBothThings() async throws {
        let (actions, activity) = actions(
            listenersAfterStop: [
                ListeningPort(port: port, address: "127.0.0.1", networkProtocol: .tcp, pid: 999, processName: "postgres"),
            ],
            outcome: .forceKilled
        )

        await actions.terminate(service())

        let entry = try XCTUnwrap(activity.events.first)
        XCTAssertEqual(entry.kind, .warning)
        XCTAssertTrue(entry.message.contains("force quit"))
        XCTAssertTrue(entry.message.contains("straight back"))
    }

    func testLaunchdAsTheParentIsTreatedAsASupervisionHint() {
        XCTAssertTrue(try! XCTUnwrap(service(parentPID: 1).process).isLikelySupervised)
        XCTAssertFalse(try! XCTUnwrap(service(parentPID: 500).process).isLikelySupervised)
    }
}
