import Darwin
import SwiftData
import XCTest
@testable import Overture

/// Pids in a process group, read from the real `ps`.
private func members(of group: Int32) async throws -> [Int32] {
    let result = try await SystemCommandRunner().run(Command(path: "/bin/ps", arguments: ["-o", "pid=", "-g", String(group)]))
    return result.standardOutput.split(whereSeparator: \.isNewline).compactMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
}

/// Command lines of the processes in a group.
private func commands(in group: Int32) async throws -> [String] {
    let result = try await SystemCommandRunner().run(Command(path: "/bin/ps", arguments: ["-o", "command=", "-g", String(group)]))
    return result.standardOutput.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
}

private func realPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
}

private func isAlive(_ pid: Int32) -> Bool {
    kill(pid, 0) == 0 || errno == EPERM
}

/// Polls a condition a bounded number of times, on the caller's actor.
private func eventually(
    within seconds: Double = 5,
    isolation: isolated (any Actor)? = #isolation,
    _ condition: () async throws -> Bool
) async rethrows -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if try await condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return try await condition()
}

// MARK: - Launcher, against real processes

final class LiveServiceLauncherTests: XCTestCase {
    private let launcher = SpawnServiceLauncher()
    private var folder: URL!
    private var groups: [Int32] = []

    override func setUpWithError() throws {
        let path = NSTemporaryDirectory() + "overture-launch-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        // The real path, since the temporary directory sits behind the /var symlink and
        // `pwd -P` reports /private/var. `resolvingSymlinksInPath` strips /private again.
        folder = URL(fileURLWithPath: realPath(path))
    }

    override func tearDownWithError() throws {
        for group in groups { _ = killpg(group, SIGKILL) }
        try? FileManager.default.removeItem(at: folder)
    }

    private func launch(_ command: String, environment: [String: String] = [:]) throws -> LaunchedProcess {
        let process = try launcher.launch(LaunchSpec(command: command, workingDirectory: folder.path, environment: environment))
        groups.append(process.processGroup)
        return process
    }

    func testAServiceLeadsANewProcessGroup() throws {
        let process = try launch("sleep 30")
        XCTAssertEqual(getpgid(process.pid), process.pid)
        XCTAssertNotEqual(process.processGroup, getpgrp())
    }

    func testStoppingTheGroupStopsEverythingTheServiceStarted() async throws {
        let process = try launch("sleep 60 & sleep 61; wait")
        let group = process.processGroup

        // Signalled only once the command runs: a SIGTERM that lands while the shell is
        // still reading .zshrc is ignored by the shell, as an interactive zsh does.
        let started = try await eventually(within: 10) { try await commands(in: group).filter { $0.hasPrefix("sleep") }.count == 2 }
        XCTAssertTrue(started, "Expected both sleeps in the group")
        let pids = try await members(of: group)

        try launcher.signal(group: group, SIGTERM)
        let gone = await eventually { !self.launcher.isGroupAlive(group) }
        XCTAssertTrue(gone)
        for pid in pids { XCTAssertFalse(isAlive(pid), "pid \(pid) survived") }
    }

    func testAProcessOutsideTheGroupIsNeverTouched() async throws {
        let bystander = Process()
        bystander.executableURL = URL(fileURLWithPath: "/bin/sleep")
        bystander.arguments = ["60"]
        try bystander.run()
        defer { bystander.terminate() }

        let process = try launch("sleep 60")
        try launcher.signal(group: process.processGroup, SIGKILL)
        _ = await process.exitStatus()

        XCTAssertTrue(bystander.isRunning)
    }

    func testOverturesOwnGroupAndLaunchdsAreRefused() {
        XCTAssertThrowsError(try launcher.signal(group: getpgrp(), SIGTERM))
        XCTAssertThrowsError(try launcher.signal(group: 1, SIGTERM))
        XCTAssertThrowsError(try launcher.signal(group: 0, SIGTERM))
    }

    func testExitCodeAndLastOutputAreReported() async throws {
        let process = try launch("echo first; echo second; echo boom >&2; exit 3")
        let exit = await process.exitStatus()
        XCTAssertEqual(exit, .exited(code: 3))

        let tail = await eventually { process.outputTail().hasSuffix("boom") }
        XCTAssertTrue(tail)
        XCTAssertEqual(process.outputTail(lines: 2), "second\nboom")
    }

    func testAMissingCommandSaysSo() async throws {
        let process = try launch("overture-no-such-command-\(UUID().uuidString.prefix(8))")
        let exit = await process.exitStatus()
        XCTAssertEqual(exit, .exited(code: 127))
        _ = await eventually { process.outputTail().contains("command not found") }
        XCTAssertTrue(process.outputTail().contains("command not found"), process.outputTail())
    }

    func testWorkingDirectoryAndEnvironmentReachTheCommand() async throws {
        let process = try launch(#"printf '%s|%s\n' "$(pwd -P)" "$OVERTURE_TEST_VALUE""#, environment: ["OVERTURE_TEST_VALUE": "it arrived"])
        _ = await process.exitStatus()
        _ = await eventually { !process.outputTail().isEmpty }
        XCTAssertEqual(process.outputTail(), "\(folder.path)|it arrived")
    }

    /// The reason for `-i`: nvm lives in `.zshrc`, which a login shell alone never reads.
    /// Pointed at a throwaway `ZDOTDIR` so the real dotfiles play no part.
    func testTheShellReadsZshrcLikeATerminalTab() async throws {
        let dotfiles = folder.appendingPathComponent("zdotdir")
        try FileManager.default.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        try "export OVERTURE_FROM_ZSHRC=loaded\n".write(to: dotfiles.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)

        let process = try launch(#"printf '%s\n' "$OVERTURE_FROM_ZSHRC""#, environment: ["ZDOTDIR": dotfiles.path])
        _ = await process.exitStatus()
        _ = await eventually { !process.outputTail().isEmpty }
        XCTAssertEqual(process.outputTail(), "loaded")
    }

    func testTheChildIsReapedNotLeftAZombie() async throws {
        let process = try launch("exit 0")
        _ = await process.exitStatus()
        XCTAssertFalse(isAlive(process.pid))
    }
}

// MARK: - Runner, with real processes and an in-memory Keychain

@MainActor
final class ServiceRunnerTests: XCTestCase {
    private var container: ModelContainer!
    private var secrets: MemorySecretStore!
    private var activity: ActivityLog!
    private var settings: AppSettings!
    private var defaultsName: String!
    private var folder: URL!
    private var takenPorts: [Int: String] = [:]
    private var runner: ServiceRunner!

    override func setUp() async throws {
        container = try ModelContainer(
            for: Workspace.self, WorkspaceService.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        secrets = MemorySecretStore()
        activity = ActivityLog()
        defaultsName = "overture-runner-tests-\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: defaultsName)!)
        let path = NSTemporaryDirectory() + "overture-runner-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        folder = URL(fileURLWithPath: realPath(path))
        takenPorts = [:]
        runner = ServiceRunner(
            launcher: SpawnServiceLauncher(),
            secrets: secrets,
            settings: settings,
            activity: activity,
            portOwner: { [unowned self] in self.takenPorts[$0] },
            gracePeriod: .milliseconds(500)
        )
    }

    override func tearDown() async throws {
        await runner.stopAll(escalate: true)
        UserDefaults().removePersistentDomain(forName: defaultsName)
        try? FileManager.default.removeItem(at: folder)
    }

    private func service(_ command: String, port: Int? = nil) -> WorkspaceService {
        let workspace = Workspace(name: "Test Project", directoryPath: folder.path)
        let service = WorkspaceService(name: "Web", command: command, expectedPort: port)
        container.mainContext.insert(workspace)
        container.mainContext.insert(service)
        service.workspace = workspace
        return service
    }

    private func waitForState(of service: WorkspaceService, _ matches: (ServiceRunner.State?) -> Bool) async -> Bool {
        await eventually { matches(self.runner.state(of: service)) }
    }

    private var lastMessage: String { activity.events.first?.message ?? "" }

    func testStartThenStop() async throws {
        let web = service("sleep 60")
        runner.start(web)
        guard case .running(let pid, _) = runner.state(of: web) else { return XCTFail("Not running: \(String(describing: runner.state(of: web)))") }
        XCTAssertEqual(runner.activeCount, 1)
        XCTAssertTrue(lastMessage.contains("Started Web in Test Project"))

        await runner.stop(web.serviceID)
        let stopped = await waitForState(of: web) { if case .stopped = $0 { true } else { false } }
        XCTAssertTrue(stopped)
        XCTAssertFalse(isAlive(pid))
        XCTAssertEqual(runner.activeCount, 0)
        XCTAssertEqual(lastMessage, "Stopped Web in Test Project.")
    }

    func testStartingTwiceLaunchesOnce() throws {
        let web = service("sleep 60")
        runner.start(web)
        guard case .running(let first, _) = runner.state(of: web) else { return XCTFail() }
        runner.start(web)
        guard case .running(let second, _) = runner.state(of: web) else { return XCTFail() }
        XCTAssertEqual(first, second)
    }

    func testSecretsReachTheProcessFromTheKeychain() async throws {
        let web = service(#"printf '%s %s\n' "$PLAIN" "$TOKEN""#)
        web.environmentValues = ["PLAIN": "visible"]
        web.secretEnvironmentKeys = ["TOKEN"]
        try secrets.setValue("s3cret", for: "TOKEN", service: web.serviceID)

        runner.start(web)
        let finished = await waitForState(of: web) {
            if case .exited(.exited(code: 0), _, let output) = $0 { output == "visible s3cret" } else { false }
        }
        XCTAssertTrue(finished, String(describing: runner.state(of: web)))
    }

    func testAMissingSecretStopsTheLaunch() {
        let web = service("sleep 60")
        web.secretEnvironmentKeys = ["TOKEN"]
        runner.start(web)
        XCTAssertEqual(runner.state(of: web), .failedToStart(ServiceRunner.StartProblem.secretMissing("TOKEN").localizedDescription))
        XCTAssertEqual(runner.activeCount, 0)
    }

    func testATakenPortIsReportedBeforeLaunching() {
        takenPorts[5173] = "Mint Theory, pid 4242"
        let web = service("sleep 60", port: 5173)
        runner.start(web)
        guard case .failedToStart(let message) = runner.state(of: web) else { return XCTFail() }
        XCTAssertTrue(message.contains("Mint Theory, pid 4242"), message)
    }

    func testAMissingWorkingDirectoryIsReported() {
        let web = service("sleep 60")
        web.workingDirectory = "does-not-exist"
        runner.start(web)
        guard case .failedToStart(let message) = runner.state(of: web) else { return XCTFail() }
        XCTAssertTrue(message.contains("does not exist"), message)
    }

    func testACrashKeepsItsExitCodeAndLastOutput() async {
        let web = service("echo listening; echo 'Error: EADDRINUSE' >&2; exit 1")
        runner.start(web)
        let crashed = await waitForState(of: web) {
            if case .exited(.exited(code: 1), _, let output) = $0 { output.hasSuffix("EADDRINUSE") } else { false }
        }
        XCTAssertTrue(crashed, String(describing: runner.state(of: web)))
        XCTAssertEqual(lastMessage, "Web in Test Project exited with code 1. Last output: Error: EADDRINUSE")
    }

    /// The shell exiting is not the service ending: what it put in the background is still
    /// in the group, and still Overture's.
    func testABackgroundChildKeepsTheServiceRunningAfterTheShellExits() async {
        let web = service("sleep 2 &")
        runner.start(web)
        try? await Task.sleep(for: .milliseconds(1200))
        XCTAssertTrue(runner.isActive(web), String(describing: runner.state(of: web)))

        let ended = await waitForState(of: web) { if case .exited = $0 { true } else { false } }
        XCTAssertTrue(ended)
    }

    func testAServiceThatIgnoresSIGTERMIsOnlyForceQuitWhenAllowed() async {
        // The program ignores SIGTERM itself. A shell `trap '' TERM` would not do: an
        // interactive zsh puts TERM back to its default for the commands it runs.
        let web = service(#"perl -e '$SIG{TERM} = "IGNORE"; open(my $f, ">", "ignoring"); close($f); sleep 60'"#)
        runner.start(web)
        guard case .running(let pid, _) = runner.state(of: web) else { return XCTFail() }
        // perl writes the marker only after it has started ignoring SIGTERM.
        let marker = folder.appendingPathComponent("ignoring").path
        let started = await eventually(within: 10) { FileManager.default.fileExists(atPath: marker) }
        XCTAssertTrue(started)

        await runner.stop(web.serviceID, escalate: false)
        XCTAssertTrue(runner.isActive(web))
        XCTAssertTrue(isAlive(pid))
        XCTAssertTrue(lastMessage.contains("did not stop and is still running"), lastMessage)

        await runner.stop(web.serviceID, escalate: true)
        let stopped = await waitForState(of: web) { if case .stopped = $0 { true } else { false } }
        XCTAssertTrue(stopped, String(describing: runner.state(of: web)))
        XCTAssertFalse(isAlive(pid))
        XCTAssertTrue(activity.events.contains { $0.message.contains("so it was force quit") })
    }

    /// An interactive zsh ignores SIGTERM for itself, so a stop that lands while it is still
    /// reading .zshrc only takes effect through force quitting. It must still leave nothing.
    func testStoppingWhileTheShellIsStartingStillStopsIt() async {
        let web = service("sleep 60")
        runner.start(web)
        guard case .running(let pid, _) = runner.state(of: web) else { return XCTFail() }

        await runner.stop(web.serviceID, escalate: true)
        let stopped = await waitForState(of: web) { if case .stopped = $0 { true } else { false } }
        XCTAssertTrue(stopped, String(describing: runner.state(of: web)))
        XCTAssertFalse(SpawnServiceLauncher().isGroupAlive(pid))
    }

    func testStopAllStopsEveryService() async {
        let web = service("sleep 60")
        let api = WorkspaceService(name: "API", command: "sleep 60")
        container.mainContext.insert(api)
        api.workspace = web.workspace

        runner.start(web)
        runner.start(api)
        XCTAssertEqual(runner.activeCount, 2)

        await runner.stopAll(escalate: true)
        let allStopped = await eventually { self.runner.activeCount == 0 }
        XCTAssertTrue(allStopped)
    }

    func testARunningServiceCannotBeForgotten() async {
        let web = service("sleep 60")
        runner.start(web)
        runner.forget(web.serviceID)
        XCTAssertTrue(runner.isActive(web))

        await runner.stop(web.serviceID)
        _ = await waitForState(of: web) { if case .stopped = $0 { true } else { false } }
        runner.forget(web.serviceID)
        XCTAssertNil(runner.state(of: web))
    }
}
