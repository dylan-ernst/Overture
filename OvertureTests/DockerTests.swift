import XCTest
@testable import Overture

/// Replays canned docker output and records every command it was asked to run.
private final class FakeDockerRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: Result<CommandResult, Error>] = [:]
    private var calls: [[String]] = []
    private var environments: [[String: String]?] = []

    /// Keyed by the first argument: "version", "ps", "start", "logs" and so on.
    func respond(to subcommand: String, exit: Int32 = 0, out: String = "", err: String = "") {
        lock.lock(); defer { lock.unlock() }
        responses[subcommand] = .success(CommandResult(exitCode: exit, standardOutput: out, standardError: err))
    }

    func fail(_ subcommand: String, with error: Error) {
        lock.lock(); defer { lock.unlock() }
        responses[subcommand] = .failure(error)
    }

    var recordedEnvironments: [[String: String]?] {
        lock.withLock { environments }
    }

    var recordedCalls: [[String]] {
        lock.lock(); defer { lock.unlock() }
        return calls
    }

    func run(_ command: Command) async throws -> CommandResult {
        let response = lock.withLock {
            calls.append(command.arguments)
            environments.append(command.environment)
            return responses[command.arguments.first ?? ""]
        }
        guard let response else {
            return CommandResult(exitCode: 1, standardOutput: "", standardError: "unexpected command")
        }
        return try response.get()
    }
}

/// One of the locator's real candidates; the fake reports only it as executable.
private let fakeCLI = "/opt/homebrew/bin/docker"

private func locator(cli: String? = fakeCLI, desktop: String? = nil) -> DockerLocator {
    DockerLocator(
        homeDirectory: "/Users/tester",
        isExecutable: { $0 == cli },
        exists: { $0 == desktop }
    )
}

private let daemonDown = "Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?\n"

/// Lines shaped exactly as `docker ps --all --no-trunc --format '{{json .}}'` prints them.
private let psOutput = """
{"Command":"\\"docker-entrypoint.sh postgres\\"","CreatedAt":"2026-12-01 10:00:00 -0800 PST","ID":"a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f9","Image":"postgres:15","Labels":"com.docker.compose.project=shop,com.docker.compose.service=db,com.docker.compose.version=2.3.3","LocalVolumes":"1","Mounts":"shop_data","Names":"shop-db-1","Networks":"shop_default","Ports":"0.0.0.0:5432->5432/tcp, :::5432->5432/tcp","RunningFor":"2 hours ago","Size":"0B","State":"running","Status":"Up 2 hours"}
{"Command":"\\"redis-server\\"","CreatedAt":"2026-11-30 09:00:00 -0800 PST","ID":"0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0","Image":"redis:7","Labels":"","LocalVolumes":"0","Mounts":"","Names":"cache","Networks":"bridge","Ports":"6379/tcp","RunningFor":"2 days ago","Size":"0B","State":"exited","Status":"Exited (0) 2 days ago"}
not json at all
{"ID":"","Names":"no-id"}
"""

// MARK: - Parsing

final class DockerOutputParserTests: XCTestCase {
    func testParsesContainersAndSkipsJunk() {
        let containers = DockerOutputParser.containers(from: psOutput)

        XCTAssertEqual(containers.count, 2, "A line that is not JSON, or has no id, is skipped")
        let db = containers[0]
        XCTAssertEqual(db.name, "shop-db-1")
        XCTAssertEqual(db.image, "postgres:15")
        XCTAssertEqual(db.state, .running)
        XCTAssertEqual(db.statusText, "Up 2 hours")
        XCTAssertEqual(db.shortID, "a1b2c3d4e5f6")
        XCTAssertEqual(db.composeProject, "shop")
        XCTAssertEqual(db.composeService, "db")
        XCTAssertEqual(db.publishedPorts, [5432], "IPv4 and IPv6 bindings of one port show once")

        let cache = containers[1]
        XCTAssertEqual(cache.state, .exited)
        XCTAssertNil(cache.composeProject)
        XCTAssertEqual(cache.publishedPorts, [], "An exposed port is not published to the host")
        XCTAssertEqual(cache.ports.first?.containerPort, 6379)
    }

    func testStateFallsBackToStatusWordingForOldCLIs() {
        XCTAssertEqual(DockerOutputParser.state(named: nil, status: "Up 3 minutes"), .running)
        XCTAssertEqual(DockerOutputParser.state(named: nil, status: "Up 3 minutes (Paused)"), .paused)
        XCTAssertEqual(DockerOutputParser.state(named: nil, status: "Restarting (1) 5 seconds ago"), .restarting)
        XCTAssertEqual(DockerOutputParser.state(named: nil, status: "Created"), .created)
        XCTAssertEqual(DockerOutputParser.state(named: nil, status: "Exited (137) 1 hour ago"), .exited)
        XCTAssertEqual(DockerOutputParser.state(named: "Running", status: "whatever"), .running, "State wins when present")
    }

    func testPortsCoverIPv6RangesAndExposedOnly() {
        let ports = DockerOutputParser.ports(from: "127.0.0.1:8000-8001->80-81/tcp, :::9000->9000/udp, 3000/tcp")

        XCTAssertEqual(ports.count, 4)
        XCTAssertEqual(ports[0], DockerPortMapping(hostIP: "127.0.0.1", hostPort: 8000, containerPort: 80, networkProtocol: "tcp"))
        XCTAssertEqual(ports[1], DockerPortMapping(hostIP: "127.0.0.1", hostPort: 8001, containerPort: 81, networkProtocol: "tcp"))
        XCTAssertEqual(ports[2], DockerPortMapping(hostIP: "::", hostPort: 9000, containerPort: 9000, networkProtocol: "udp"))
        XCTAssertEqual(ports[3], DockerPortMapping(hostIP: nil, hostPort: nil, containerPort: 3000, networkProtocol: "tcp"))
        XCTAssertTrue(DockerOutputParser.ports(from: "").isEmpty)
    }

    func testPortRangesAreBoundedAndValidated() {
        XCTAssertEqual(DockerOutputParser.portRange("5432"), [5432])
        XCTAssertEqual(DockerOutputParser.portRange("10-12"), [10, 11, 12])
        XCTAssertEqual(DockerOutputParser.portRange("1-60000"), [], "A huge range is not listed port by port")
        XCTAssertEqual(DockerOutputParser.portRange("12-10"), [])
        XCTAssertEqual(DockerOutputParser.portRange("99999"), [])
        XCTAssertEqual(DockerOutputParser.portRange("abc"), [])
        XCTAssertEqual(DockerOutputParser.portRange("80-"), [])
    }

    func testLabelsKeepTheValueAfterTheFirstEquals() {
        let labels = DockerOutputParser.labels(from: "a=1,b=x=y,=skipped,novalue")
        XCTAssertEqual(labels, ["a": "1", "b": "x=y"])
    }

    func testDaemonDownWordingAndFailureMessages() {
        XCTAssertTrue(DockerOutputParser.meansDaemonIsDown(daemonDown))
        XCTAssertFalse(DockerOutputParser.meansDaemonIsDown("permission denied while trying to connect"))
        XCTAssertEqual(
            DockerOutputParser.failureMessage(from: "\nError response from daemon: No such container: abc\n", fallback: "x"),
            "No such container: abc"
        )
        XCTAssertEqual(DockerOutputParser.failureMessage(from: "  \n", fallback: "fallback"), "fallback")
    }

    func testLogLinesInterleaveBothStreamsByTime() {
        let out = """
        2026-12-02T10:00:00.5Z first out
        2026-12-02T10:00:02Z third out\r
        """
        let err = """
        2026-12-02T10:00:01.000000001Z second err
        2026-12-02T10:00:00.25Z zeroth err
        untimed line
        """

        let lines = DockerOutputParser.logLines(standardOutput: out, standardError: err, limit: 10)

        XCTAssertEqual(lines.map(\.text), ["untimed line", "zeroth err", "first out", "second err", "third out"])
        XCTAssertEqual(lines.map(\.isError), [true, true, false, true, false])
        XCTAssertEqual(
            DockerOutputParser.logLines(standardOutput: out, standardError: err, limit: 2).map(\.text),
            ["second err", "third out"],
            "The newest lines are the ones kept"
        )
    }

    func testTimestampSortKeysPadTheFraction() {
        XCTAssertEqual(DockerOutputParser.sortKey(forTimestamp: "2026-12-02T10:00:00.5Z"), "2026-12-02T10:00:00.500000000")
        XCTAssertEqual(DockerOutputParser.sortKey(forTimestamp: "2026-12-02T10:00:00Z"), "2026-12-02T10:00:00.000000000")
        XCTAssertNil(DockerOutputParser.sortKey(forTimestamp: "hello"))
        XCTAssertNil(DockerOutputParser.sortKey(forTimestamp: "2026-12-02 10:00:00Z"))
        XCTAssertNil(DockerOutputParser.sortKey(forTimestamp: "2026-12-02T10:00:00.12345678901Z"))
    }
}

// MARK: - Locator and client

final class DockerClientTests: XCTestCase {
    func testLocatorPrefersTheFirstUsualPath() {
        let both = DockerLocator(
            homeDirectory: "/Users/tester",
            isExecutable: { ["/opt/homebrew/bin/docker", "/Users/tester/.orbstack/bin/docker"].contains($0) },
            exists: { $0 == "/Users/tester/Applications/Docker.app" }
        )
        XCTAssertEqual(both.cliPath(), "/opt/homebrew/bin/docker")
        XCTAssertEqual(both.desktopAppURL()?.path, "/Users/tester/Applications/Docker.app")
        XCTAssertNil(locator(cli: nil).cliPath())
    }

    func testStatusWithNoCLIIsNotInstalled() async {
        let runner = FakeDockerRunner()
        let status = await DockerCLIClient(runner: runner, locator: locator(cli: nil)).status()
        XCTAssertEqual(status, .notInstalled)
        XCTAssertTrue(runner.recordedCalls.isEmpty, "Nothing is run when there is nothing to run")
    }

    func testStatusReadsTheServerVersion() async {
        let runner = FakeDockerRunner()
        runner.respond(to: "version", out: "24.0.7\n")
        let status = await DockerCLIClient(runner: runner, locator: locator()).status()
        XCTAssertEqual(status, .running(serverVersion: "24.0.7"))
        XCTAssertEqual(runner.recordedCalls, [["version", "--format", "{{.Server.Version}}"]])
    }

    func testStatusWithAStoppedDaemonOffersDockerDesktop() async {
        let runner = FakeDockerRunner()
        runner.respond(to: "version", exit: 1, err: daemonDown)
        let desktop = "/Applications/Docker.app"
        let status = await DockerCLIClient(runner: runner, locator: locator(desktop: desktop)).status()
        XCTAssertEqual(status, .notRunning(desktopAppURL: URL(fileURLWithPath: desktop)))
    }

    func testStatusThatTimesOutReadsAsNotRunning() async {
        let runner = FakeDockerRunner()
        runner.fail("version", with: CommandError.timedOut(fakeCLI))
        let status = await DockerCLIClient(runner: runner, locator: locator()).status()
        XCTAssertEqual(status, .notRunning(desktopAppURL: nil))
    }

    func testAnyOtherFailureIsUnavailableInDockersWords() async {
        let runner = FakeDockerRunner()
        runner.respond(to: "version", exit: 1, err: "permission denied while trying to connect to the Docker daemon socket\n")
        let status = await DockerCLIClient(runner: runner, locator: locator()).status()
        XCTAssertEqual(status, .unavailable("permission denied while trying to connect to the Docker daemon socket"))
    }

    func testActionsPassTheIDAsItsOwnArgument() async throws {
        let runner = FakeDockerRunner()
        runner.respond(to: "stop")
        runner.respond(to: "logs", out: "2026-12-02T10:00:00Z hello\n")
        let client = DockerCLIClient(runner: runner, locator: locator())
        let id = "a1b2c3d4e5f6"

        try await client.perform(.stop, on: id)
        let lines = try await client.logs(of: id, lines: 50)

        XCTAssertEqual(runner.recordedCalls, [
            ["stop", id],
            ["logs", "--timestamps", "--tail", "50", id],
        ])
        XCTAssertEqual(lines.map(\.text), ["hello"])
    }

    func testAnythingButAHexIDIsRefusedBeforeDockerRuns() async {
        let runner = FakeDockerRunner()
        let client = DockerCLIClient(runner: runner, locator: locator())

        for bad in ["", "--rm", "shop-db-1", "ABCDEF", "a1b2; rm -rf ~", String(repeating: "a", count: 65)] {
            do {
                try await client.perform(.start, on: bad)
                XCTFail("\(bad) should have been refused")
            } catch {
                XCTAssertTrue(error is DockerCommandError)
            }
        }
        XCTAssertTrue(runner.recordedCalls.isEmpty)
    }

    func testAFailedActionCarriesDockersMessage() async {
        let runner = FakeDockerRunner()
        runner.respond(to: "start", exit: 1, err: "Error response from daemon: driver failed programming external connectivity: Bind for 0.0.0.0:5432 failed: port is already allocated\n")
        do {
            try await DockerCLIClient(runner: runner, locator: locator()).perform(.start, on: "abc123")
            XCTFail("A non-zero exit must throw")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "driver failed programming external connectivity: Bind for 0.0.0.0:5432 failed: port is already allocated"
            )
        }
    }

    /// The real CLI on this machine, whatever state it is in. It must give one of the honest
    /// answers, never a parse failure, and must come back well inside its timeout.
    func testLiveStatusOnThisMac() async throws {
        let live = DockerLocator()
        try XCTSkipIf(live.cliPath() == nil, "No docker CLI on this machine")

        let started = Date()
        let status = await DockerCLIClient(runner: SystemCommandRunner(), locator: live).status()

        XCTAssertLessThan(Date().timeIntervalSince(started), 6)
        switch status {
        case .running(let version):
            XCTAssertFalse(version.isEmpty)
            let containers = try await DockerCLIClient(runner: SystemCommandRunner(), locator: live).containers()
            XCTAssertTrue(containers.allSatisfy { !$0.id.isEmpty })
        case .notRunning:
            break
        case .notInstalled, .unavailable:
            XCTFail("Unexpected status with a CLI present: \(status)")
        }
    }
}

// MARK: - View model

/// A Docker that answers from memory, for the screen's state.
private final class FakeDocker: DockerControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var _status: DockerStatus = .running(serverVersion: "24.0.7")
    private var _containers: [DockerContainer] = []
    private var _failure: String?
    private var _actions: [(DockerContainerAction, String)] = []

    func set(status: DockerStatus? = nil, containers: [DockerContainer]? = nil, failure: String?? = nil) {
        lock.lock(); defer { lock.unlock() }
        if let status { _status = status }
        if let containers { _containers = containers }
        if let failure { _failure = failure }
    }

    var actions: [(DockerContainerAction, String)] {
        lock.lock(); defer { lock.unlock() }
        return _actions
    }

    func status() async -> DockerStatus {
        lock.withLock { _status }
    }

    func containers() async throws -> [DockerContainer] {
        lock.withLock { _containers }
    }

    func perform(_ action: DockerContainerAction, on containerID: String) async throws {
        let failure = lock.withLock {
            _actions.append((action, containerID))
            return _failure
        }
        if let failure { throw DockerCommandError(message: failure) }
    }

    func logs(of containerID: String, lines: Int) async throws -> [DockerLogLine] { [] }

    private var _stats: [String: DockerStats] = [:]
    private var _statsCalls = 0
    private var _composeCalls: [(DockerComposeAction, String)] = []

    func set(stats: [String: DockerStats]) {
        lock.withLock { _stats = stats }
    }

    var statsCalls: Int { lock.withLock { _statsCalls } }
    var composeCalls: [(DockerComposeAction, String)] { lock.withLock { _composeCalls } }

    func stats() async throws -> [String: DockerStats] {
        lock.withLock {
            _statsCalls += 1
            return _stats
        }
    }

    func compose(_ action: DockerComposeAction, project: DockerComposeProject) async throws {
        let failure = lock.withLock {
            _composeCalls.append((action, project.name))
            return _failure
        }
        if let failure { throw DockerCommandError(message: failure) }
    }
}

private func container(_ name: String, id: String, state: DockerContainer.State, ports: [Int] = []) -> DockerContainer {
    DockerContainer(
        id: id,
        name: name,
        image: "\(name):latest",
        state: state,
        statusText: state.title,
        ports: ports.map { DockerPortMapping(hostIP: "0.0.0.0", hostPort: $0, containerPort: $0, networkProtocol: "tcp") },
        composeProject: nil,
        composeService: nil
    )
}

@MainActor
final class DockerViewModelTests: XCTestCase {
    func testRefreshSortsRunningFirstThenByName() async {
        let docker = FakeDocker()
        docker.set(containers: [
            container("zeta", id: "01", state: .exited),
            container("beta", id: "02", state: .running),
            container("alpha", id: "03", state: .exited),
            container("gamma", id: "04", state: .paused),
        ])
        let model = DockerViewModel(client: docker, activity: ActivityLog())

        await model.refresh()

        XCTAssertEqual(model.containers.map(\.name), ["beta", "gamma", "alpha", "zeta"])
        XCTAssertEqual(model.count(for: .running), 2)
        XCTAssertEqual(model.count(for: .stopped), 2)
    }

    func testFilterAndSearch() async {
        let docker = FakeDocker()
        docker.set(containers: [
            container("web", id: "01", state: .running, ports: [3000]),
            container("db", id: "02", state: .exited, ports: [5432]),
        ])
        let model = DockerViewModel(client: docker, activity: ActivityLog())
        await model.refresh()

        model.filter = .running
        XCTAssertEqual(model.visibleContainers.map(\.name), ["web"])

        model.filter = .all
        model.query = "543"
        XCTAssertEqual(model.visibleContainers.map(\.name), ["db"], "Search matches a published port")

        model.query = "nothing"
        XCTAssertTrue(model.isEmptyBecauseOfFilter)
    }

    func testAStoppedDaemonClearsTheListAndLogsTheChange() async {
        let docker = FakeDocker()
        docker.set(containers: [container("web", id: "01", state: .running)])
        let activity = ActivityLog()
        let model = DockerViewModel(client: docker, activity: activity)

        await model.refresh()
        XCTAssertTrue(activity.events.isEmpty, "The first reading is not a change")

        docker.set(status: .notRunning(desktopAppURL: nil))
        await model.refresh()

        XCTAssertTrue(model.containers.isEmpty)
        XCTAssertEqual(activity.events.first?.message, "Docker stopped answering.")
    }

    func testPollingRunsNothingWhileTheWindowIsHidden() async throws {
        let runner = FakeDockerRunner()
        runner.respond(to: "version", out: "24.0.7\n")
        runner.respond(to: "ps")
        let model = DockerViewModel(client: DockerCLIClient(runner: runner, locator: locator()), activity: ActivityLog())

        let hidden = Task { await model.poll(while: { false }) }
        try await Task.sleep(for: .milliseconds(200))
        hidden.cancel()
        XCTAssertTrue(runner.recordedCalls.isEmpty, "No docker command while the window is closed")
        XCTAssertNil(model.status)

        let shown = Task { await model.poll(while: { true }) }
        try await Task.sleep(for: .milliseconds(200))
        shown.cancel()
        XCTAssertEqual(runner.recordedCalls.map { $0[0] }, ["version", "ps"])
        XCTAssertEqual(model.status, .running(serverVersion: "24.0.7"))
    }

    func testAFailedActionStaysOnItsRowAndIsLogged() async {
        let docker = FakeDocker()
        let web = container("web", id: "0a", state: .exited)
        docker.set(containers: [web], failure: "port is already allocated")
        let activity = ActivityLog()
        let model = DockerViewModel(client: docker, activity: activity)
        await model.refresh()

        await model.perform(.start, on: web)

        XCTAssertEqual(docker.actions.map(\.0), [.start])
        XCTAssertEqual(docker.actions.map(\.1), ["0a"])
        XCTAssertEqual(model.actionErrors["0a"], "port is already allocated")
        XCTAssertNil(model.pending["0a"], "Nothing is left pending once the action ends")
        XCTAssertEqual(activity.events.first?.kind, .failure)
        XCTAssertEqual(activity.events.first?.subject.tagTitle, "web")

        docker.set(failure: .some(nil))
        await model.perform(.start, on: web)
        XCTAssertNil(model.actionErrors["0a"], "A later try clears the old error")
        XCTAssertEqual(activity.events.first?.message, "Started container web.")
    }
}

// MARK: - Compose and stats

final class DockerComposeTests: XCTestCase {
    private let composeLabels = "com.docker.compose.project=shop,com.docker.compose.service=db,com.docker.compose.project.working_dir=/Users/tester/shop,com.docker.compose.project.config_files=/Users/tester/shop/compose.yaml,/Users/tester/shop/compose.override.yaml,com.docker.compose.version=2.2.3"

    func testConfigFilesSurviveTheCommasDockerJoinsLabelsWith() {
        let labels = DockerOutputParser.labels(from: composeLabels)
        XCTAssertEqual(labels["com.docker.compose.project.config_files"], "/Users/tester/shop/compose.yaml,/Users/tester/shop/compose.override.yaml")
        XCTAssertEqual(labels["com.docker.compose.version"], "2.2.3", "The label after the list still parses")

        let line = #"{"ID":"abc123","Names":"shop-db-1","Image":"postgres:15","State":"running","Status":"Up","Labels":"\#(composeLabels)"}"#
        let container = DockerOutputParser.containers(from: line)[0]
        XCTAssertEqual(container.composeWorkingDirectory, "/Users/tester/shop")
        XCTAssertEqual(container.composeConfigFiles, ["/Users/tester/shop/compose.yaml", "/Users/tester/shop/compose.override.yaml"])
    }

    func testGroupingSplitsProjectsFromStandaloneAndKeepsOrder() {
        func make(_ name: String, project: String?) -> DockerContainer {
            var container = DockerContainer(
                id: name, name: name, image: "x", state: .running, statusText: "Up", ports: [],
                composeProject: project, composeService: name
            )
            container.composeConfigFiles = project == nil ? [] : ["/p/\(project!)/compose.yaml"]
            return container
        }
        let groups = DockerComposeProject.group([
            make("web", project: "shop"), make("solo", project: nil), make("api", project: "blog"), make("db", project: "shop"),
        ])

        XCTAssertEqual(groups.projects.map(\.name), ["blog", "shop"])
        XCTAssertEqual(groups.projects[1].containers.map(\.name), ["web", "db"])
        XCTAssertEqual(groups.projects[1].configFiles, ["/p/shop/compose.yaml"])
        XCTAssertEqual(groups.standalone.map(\.name), ["solo"])
    }

    private func project(files: [String] = ["/p/shop/compose.yaml"], name: String = "shop") -> DockerComposeProject {
        DockerComposeProject(name: name, workingDirectory: "/p/shop", configFiles: files, containers: [])
    }

    func testComposeArgumentsPassTheRecordedFolderAndFiles() throws {
        let arguments = try DockerCLIClient.composeArguments(.up, project: project(), fileExists: { _ in true })
        XCTAssertEqual(arguments, [
            "compose", "--project-name", "shop", "--project-directory", "/p/shop",
            "--file", "/p/shop/compose.yaml", "up", "--detach",
        ])
    }

    func testMissingFilesBlockUpButNotTheRest() throws {
        XCTAssertThrowsError(try DockerCLIClient.composeArguments(.up, project: project(), fileExists: { _ in false })) { error in
            XCTAssertEqual(error.localizedDescription, "shop cannot be brought up: /p/shop/compose.yaml is missing.")
        }
        XCTAssertThrowsError(try DockerCLIClient.composeArguments(.up, project: project(files: []), fileExists: { _ in true }))

        let down = try DockerCLIClient.composeArguments(.down, project: project(), fileExists: { _ in false })
        XCTAssertEqual(down, ["compose", "--project-name", "shop", "down"], "By name, since Compose finds containers by label")
    }

    func testProjectNamesFollowComposesRule() {
        for good in ["shop", "my-app_2", "9lives"] {
            XCTAssertTrue(DockerCLIClient.isValidProjectName(good), good)
        }
        for bad in ["", "-rm", "_x", "Shop", "my app", "a;b", "café"] {
            XCTAssertFalse(DockerCLIClient.isValidProjectName(bad), bad)
            XCTAssertThrowsError(try DockerCLIClient.composeArguments(.stop, project: project(name: bad), fileExists: { _ in true }))
        }
    }

    func testEveryDockerCommandCarriesASearchPathForCredentialHelpers() async throws {
        let runner = FakeDockerRunner()
        runner.respond(to: "compose")
        let client = DockerCLIClient(runner: runner, locator: locator())

        try await client.compose(.stop, project: project())

        XCTAssertEqual(runner.recordedCalls.first?.first, "compose")
        XCTAssertEqual(
            runner.recordedEnvironments.first??["PATH"],
            "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "The CLI's own folder first, no folder twice"
        )
    }

    /// The override has to reach the child for real, not just sit on the `Command`.
    func testCommandEnvironmentReachesTheChildProcess() async throws {
        let result = try await SystemCommandRunner().run(Command(
            path: "/usr/bin/env",
            arguments: [],
            environment: ["PATH": "/overture/test:/usr/bin", "OVERTURE_PROBE": "1"]
        ))
        let lines = result.standardOutput.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines.contains("PATH=/overture/test:/usr/bin"))
        XCTAssertTrue(lines.contains("OVERTURE_PROBE=1"))
        XCTAssertTrue(lines.contains { $0.hasPrefix("HOME=") }, "Everything else is inherited")
    }

    func testStatsParsing() {
        let output = """
        {"BlockIO":"0B / 0B","CPUPerc":"12.34%","Container":"abc","ID":"abc123","MemPerc":"0.31%","MemUsage":"24.5MiB / 7.66GiB","Name":"shop-db-1","NetIO":"1kB / 0B","PIDs":"7"}
        {"CPUPerc":"--","ID":"def456","MemUsage":"-- / --"}
        {"CPUPerc":"0.00%","ID":"fed789","MemUsage":"512B / 1GB"}
        """
        let stats = DockerOutputParser.stats(from: output)

        XCTAssertEqual(stats.count, 2, "A container mid-stop prints dashes, which is no reading")
        XCTAssertEqual(stats["abc123"]?.cpuPercent ?? -1, 12.34, accuracy: 0.001)
        XCTAssertEqual(stats["abc123"]?.memoryBytes, UInt64(24.5 * 1024 * 1024))
        XCTAssertEqual(stats["abc123"]?.memoryLimitBytes, UInt64(7.66 * 1024 * 1024 * 1024))
        XCTAssertEqual(stats["fed789"]?.memoryBytes, 512)
        XCTAssertEqual(stats["fed789"]?.memoryLimitBytes, 1_000_000_000)
        XCTAssertNil(DockerOutputParser.bytes("12XB"))
        XCTAssertNil(DockerOutputParser.percent("abc%"))
        XCTAssertNil(DockerOutputParser.percent("-1%"))
    }
}

@MainActor
final class DockerStatsModelTests: XCTestCase {
    private func running(_ id: String) -> DockerContainer {
        DockerContainer(id: id, name: id, image: "x", state: .running, statusText: "Up", ports: [], composeProject: nil, composeService: nil)
    }

    func testStatsAreReadOnlyWhileTheScreenWantsThem() async {
        let docker = FakeDocker()
        docker.set(containers: [running("aa")])
        docker.set(stats: ["aa": DockerStats(cpuPercent: 5, memoryBytes: 100, memoryLimitBytes: 1000)])
        let model = DockerViewModel(client: docker, activity: ActivityLog())

        await model.refresh()
        XCTAssertEqual(docker.statsCalls, 0, "The sidebar count does not pay for stats")
        XCTAssertTrue(model.stats.isEmpty)

        model.wantsStats = true
        await model.refresh()
        XCTAssertEqual(docker.statsCalls, 1)
        XCTAssertEqual(model.stats["aa"]?.memoryBytes, 100)

        model.wantsStats = false
        XCTAssertTrue(model.stats.isEmpty, "Leaving the screen drops readings that would go stale")
        XCTAssertTrue(model.cpuHistory.isEmpty)
    }

    func testHistoryIsCappedAndForgetsStoppedContainers() async {
        let docker = FakeDocker()
        docker.set(containers: [running("aa"), running("bb")])
        let model = DockerViewModel(client: docker, activity: ActivityLog())
        model.wantsStats = true

        for reading in 1...(DockerViewModel.cpuHistoryLength + 5) {
            docker.set(stats: [
                "aa": DockerStats(cpuPercent: Double(reading), memoryBytes: 1, memoryLimitBytes: 1),
                // A CLI that ignores --no-trunc keys by the short id.
                "bb": DockerStats(cpuPercent: 1, memoryBytes: 1, memoryLimitBytes: 1),
            ])
            await model.refresh()
        }
        XCTAssertEqual(model.cpuHistory["aa"]?.count, DockerViewModel.cpuHistoryLength)
        XCTAssertEqual(model.cpuHistory["aa"]?.last, Double(DockerViewModel.cpuHistoryLength + 5))
        XCTAssertNotNil(model.stats["bb"])

        var stopped = running("bb")
        stopped = DockerContainer(id: stopped.id, name: "bb", image: "x", state: .exited, statusText: "Exited", ports: [], composeProject: nil, composeService: nil)
        docker.set(containers: [running("aa"), stopped])
        await model.refresh()
        XCTAssertNil(model.stats["bb"])
        XCTAssertNil(model.cpuHistory["bb"])
    }

    func testAFailedComposeActionStaysOnItsProjectAndIsLogged() async {
        let docker = FakeDocker()
        docker.set(failure: "no such service")
        let activity = ActivityLog()
        let model = DockerViewModel(client: docker, activity: activity)
        let shop = DockerComposeProject(name: "shop", workingDirectory: "/p/shop", configFiles: [], containers: [])

        await model.perform(.restart, on: shop)

        XCTAssertEqual(docker.composeCalls.map(\.0), [.restart])
        XCTAssertEqual(model.composeErrors["shop"], "no such service")
        XCTAssertNil(model.composePending["shop"])
        XCTAssertEqual(activity.events.first?.message, "Could not restart Compose project shop: no such service")
        XCTAssertEqual(activity.events.first?.subject.tagTitle, "shop")
    }
}
