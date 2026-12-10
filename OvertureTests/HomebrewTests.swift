import XCTest
@testable import Overture

/// Replays canned brew output per executable and records every command it was asked to run.
private final class FakeBrewRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    /// Keyed by "<brew path> <second argument>": "info", "start", "stop", "restart".
    private var responses: [String: Result<CommandResult, Error>] = [:]
    private var commands: [Command] = []

    func respond(brew: String, to subcommand: String, exit: Int32 = 0, out: String = "", err: String = "") {
        lock.withLock {
            responses["\(brew) \(subcommand)"] = .success(CommandResult(exitCode: exit, standardOutput: out, standardError: err))
        }
    }

    func fail(brew: String, _ subcommand: String, with error: Error) {
        lock.withLock { responses["\(brew) \(subcommand)"] = .failure(error) }
    }

    var recorded: [Command] { lock.withLock { commands } }

    func run(_ command: Command) async throws -> CommandResult {
        let response = lock.withLock {
            commands.append(command)
            let subcommand = command.arguments.count > 1 ? command.arguments[1] : ""
            return responses["\(command.executableURL.path) \(subcommand)"]
        }
        guard let response else {
            return CommandResult(exitCode: 1, standardOutput: "", standardError: "Error: unexpected command")
        }
        return try response.get()
    }
}

private let armBrew = "/opt/homebrew/bin/brew"
private let intelBrew = "/usr/local/bin/brew"

private func locator(_ brews: Set<String> = [armBrew]) -> HomebrewLocator {
    HomebrewLocator(isExecutable: { brews.contains($0) })
}

/// Shaped exactly as `brew services info --all --json` prints it (Homebrew 4.x and later).
private let infoOutput = """
[
  {
    "name": "postgresql@15",
    "service_name": "homebrew.mxcl.postgresql@15",
    "running": true,
    "loaded": true,
    "schedulable": false,
    "pid": 812,
    "exit_code": 0,
    "user": "tester",
    "status": "started",
    "file": "/Users/tester/Library/LaunchAgents/homebrew.mxcl.postgresql@15.plist",
    "registered": true,
    "loaded_file": "/Users/tester/Library/LaunchAgents/homebrew.mxcl.postgresql@15.plist",
    "command": "/opt/homebrew/opt/postgresql@15/bin/postgres -D /opt/homebrew/var/postgresql@15",
    "working_dir": "/opt/homebrew",
    "root_dir": null,
    "log_path": "/opt/homebrew/var/log/postgresql@15.log",
    "error_log_path": "/opt/homebrew/var/log/postgresql@15.log",
    "interval": null,
    "cron": null
  },
  {
    "name": "redis",
    "running": false,
    "loaded": true,
    "pid": null,
    "exit_code": 78,
    "user": "tester",
    "status": "error",
    "file": "/Users/tester/Library/LaunchAgents/homebrew.mxcl.redis.plist",
    "command": "/opt/homebrew/opt/redis/bin/redis-server /opt/homebrew/etc/redis.conf",
    "log_path": "/opt/homebrew/var/log/redis.log",
    "error_log_path": "/opt/homebrew/var/log/redis.err.log"
  },
  {
    "name": "unbound",
    "running": false,
    "loaded": false,
    "pid": null,
    "exit_code": null,
    "user": null,
    "status": "none",
    "file": "/opt/homebrew/opt/unbound/homebrew.mxcl.unbound.plist"
  },
  {
    "name": "dnsmasq",
    "running": true,
    "pid": 90,
    "user": "root",
    "status": "started"
  },
  { "running": true }
]
"""

final class HomebrewOutputParserTests: XCTestCase {
    func testParsesEveryFieldAndSkipsEntriesWithNoName() throws {
        let services = try HomebrewOutputParser.services(from: infoOutput, prefix: "/opt/homebrew")

        XCTAssertEqual(services.map(\.name), ["postgresql@15", "redis", "unbound", "dnsmasq"])

        let postgres = services[0]
        XCTAssertEqual(postgres.id, "/opt/homebrew:postgresql@15")
        XCTAssertEqual(postgres.status, .started)
        XCTAssertTrue(postgres.isUp)
        XCTAssertEqual(postgres.pid, 812)
        XCTAssertEqual(postgres.statusTitle, "Running")
        XCTAssertEqual(postgres.logPath, "/opt/homebrew/var/log/postgresql@15.log")
        XCTAssertEqual(postgres.command, "/opt/homebrew/opt/postgresql@15/bin/postgres -D /opt/homebrew/var/postgresql@15")

        let redis = services[1]
        XCTAssertFalse(redis.isUp)
        XCTAssertEqual(redis.statusTitle, "Failed, exit code 78")
        XCTAssertEqual(redis.tone, .red)
        XCTAssertEqual(redis.preferredLogPath, "/opt/homebrew/var/log/redis.err.log", "A failed service opens its error log")

        XCTAssertEqual(services[2].statusTitle, "Stopped")
        XCTAssertNil(services[2].pid)
        XCTAssertTrue(services[3].needsRoot)
    }

    func testEmptyOutputIsNoServicesAndJunkIsAnError() throws {
        XCTAssertEqual(try HomebrewOutputParser.services(from: "\n", prefix: "/opt/homebrew"), [])
        XCTAssertEqual(try HomebrewOutputParser.services(from: "[]", prefix: "/opt/homebrew"), [])
        XCTAssertThrowsError(try HomebrewOutputParser.services(from: "Warning: something", prefix: "/opt/homebrew"))
    }

    func testAnUnknownStatusWordAndAStalePidAreNotTrusted() throws {
        let output = #"[{"name":"x","status":"brand-new","pid":0,"running":false}]"#
        let service = try XCTUnwrap(HomebrewOutputParser.services(from: output, prefix: "/usr/local").first)
        XCTAssertEqual(service.status, .unknown)
        XCTAssertNil(service.pid)
        XCTAssertEqual(service.tone, .orange)
    }

    func testFailureMessagesPreferHomebrewsErrorLine() {
        XCTAssertEqual(
            HomebrewOutputParser.failureMessage(
                from: "==> Downloading something\nError: Formula `nope` has not implemented #plist, #service or installed a locatable service file\n",
                fallback: "x"
            ),
            "Formula `nope` has not implemented #plist, #service or installed a locatable service file"
        )
        XCTAssertEqual(HomebrewOutputParser.failureMessage(from: "  \n", fallback: "fallback"), "fallback")
        XCTAssertEqual(HomebrewOutputParser.failureMessage(from: "plain words\n", fallback: "x"), "plain words")
    }
}

final class HomebrewClientTests: XCTestCase {
    func testLocatorFindsEachInstallInOrder() {
        XCTAssertEqual(locator([intelBrew, armBrew]).installations().map(\.prefix), ["/opt/homebrew", "/usr/local"])
        XCTAssertEqual(locator([intelBrew]).installations().map(\.prefix), ["/usr/local"])
        XCTAssertTrue(locator([]).installations().isEmpty)
    }

    func testNoBrewMeansNoInstallsAndNoCommands() async {
        let runner = FakeBrewRunner()
        let listing = await HomebrewCLIClient(runner: runner, locator: locator([])).listing()

        XCTAssertTrue(listing.installations.isEmpty)
        XCTAssertFalse(listing.allFailed)
        XCTAssertTrue(runner.recorded.isEmpty)
    }

    func testBothInstallsAreListedAndOneFailingKeepsTheOther() async {
        let runner = FakeBrewRunner()
        runner.respond(brew: armBrew, to: "info", out: infoOutput)
        runner.respond(brew: intelBrew, to: "info", exit: 1, err: "Error: Unknown command: services\n")

        let listing = await HomebrewCLIClient(runner: runner, locator: locator([armBrew, intelBrew])).listing()

        XCTAssertEqual(listing.installations.map(\.prefix), ["/opt/homebrew", "/usr/local"])
        XCTAssertEqual(listing.services.count, 4)
        XCTAssertTrue(listing.services.allSatisfy { $0.prefix == "/opt/homebrew" })
        XCTAssertEqual(listing.failures, ["/usr/local": "Unknown command: services"])
        XCTAssertFalse(listing.allFailed)
    }

    func testEveryCommandIsAnArgumentArrayWithUpdatesOff() async throws {
        let runner = FakeBrewRunner()
        runner.respond(brew: armBrew, to: "info", out: "[]")
        runner.respond(brew: armBrew, to: "restart")
        let client = HomebrewCLIClient(runner: runner, locator: locator())

        _ = await client.listing()
        let service = try XCTUnwrap(HomebrewOutputParser.services(from: infoOutput, prefix: "/opt/homebrew").first)
        try await client.perform(.restart, on: service)

        XCTAssertEqual(runner.recorded.map(\.arguments), [
            ["services", "info", "--all", "--json"],
            ["services", "restart", "postgresql@15"],
        ])
        for command in runner.recorded {
            XCTAssertEqual(command.executableURL.path, armBrew)
            XCTAssertEqual(command.environment?["HOMEBREW_NO_AUTO_UPDATE"], "1")
            XCTAssertTrue(command.environment?["PATH"]?.hasPrefix("/opt/homebrew/bin:") == true)
        }
    }

    func testAnActionGoesToTheBrewOfItsOwnInstall() async throws {
        let runner = FakeBrewRunner()
        runner.respond(brew: intelBrew, to: "stop")
        let intelService = try XCTUnwrap(HomebrewOutputParser.services(from: infoOutput, prefix: "/usr/local").first)

        try await HomebrewCLIClient(runner: runner, locator: locator([armBrew, intelBrew])).perform(.stop, on: intelService)

        XCTAssertEqual(runner.recorded.map(\.executableURL.path), [intelBrew])
    }

    func testBadNamesAndRootServicesAreRefusedBeforeBrewRuns() async throws {
        let runner = FakeBrewRunner()
        let client = HomebrewCLIClient(runner: runner, locator: locator())
        let services = try HomebrewOutputParser.services(from: infoOutput, prefix: "/opt/homebrew")

        for name in ["--force", "", "Redis", "a b", "x;rm", "../etc"] {
            XCTAssertThrowsError(try HomebrewCLIClient.validate(name), name)
        }
        for name in ["postgresql@15", "redis", "php@8.3", "gtk+3", "mongodb-community_7"] {
            XCTAssertNoThrow(try HomebrewCLIClient.validate(name), name)
        }

        do {
            try await client.perform(.stop, on: services[3])
            XCTFail("A root service must not reach brew")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("sudo"))
        }
        XCTAssertTrue(runner.recorded.isEmpty)
    }

    func testAFailedActionCarriesHomebrewsMessage() async throws {
        let runner = FakeBrewRunner()
        runner.respond(brew: armBrew, to: "start", exit: 1, err: "Error: Failure while executing; `/bin/launchctl bootstrap gui/501` exited with 5.\n")
        let service = try XCTUnwrap(HomebrewOutputParser.services(from: infoOutput, prefix: "/opt/homebrew").first)

        do {
            try await HomebrewCLIClient(runner: runner, locator: locator()).perform(.start, on: service)
            XCTFail("Expected the failure to surface")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Failure while executing; `/bin/launchctl bootstrap gui/501` exited with 5.")
        }
    }

    /// The real brew on this machine. It must answer with a list, never a failure, and well
    /// inside its timeout.
    func testLiveListingOnThisMac() async throws {
        let live = HomebrewLocator()
        try XCTSkipIf(live.installations().isEmpty, "No Homebrew on this machine")

        let started = Date()
        let listing = await HomebrewCLIClient(runner: SystemCommandRunner(), locator: live).listing()

        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
        XCTAssertEqual(listing.failures, [:])
        XCTAssertTrue(listing.services.allSatisfy { !$0.name.isEmpty && live.installations().map(\.prefix).contains($0.prefix) })
    }
}

// MARK: - View model

/// A Homebrew that answers from memory, for the screen's state.
private final class FakeHomebrew: HomebrewControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var _listing = HomebrewListing(installations: [HomebrewInstallation(prefix: "/opt/homebrew")], services: [], failures: [:])
    private var _failure: String?
    private var _actions: [(HomebrewServiceAction, String)] = []
    private var _listings = 0

    func set(services: [HomebrewService]? = nil, failure: String?? = nil) {
        lock.withLock {
            if let services { _listing = HomebrewListing(installations: _listing.installations, services: services, failures: [:]) }
            if let failure { _failure = failure }
        }
    }

    var actions: [(HomebrewServiceAction, String)] { lock.withLock { _actions } }
    var listings: Int { lock.withLock { _listings } }

    func listing() async -> HomebrewListing {
        lock.withLock {
            _listings += 1
            return _listing
        }
    }

    func perform(_ action: HomebrewServiceAction, on service: HomebrewService) async throws {
        let failure = lock.withLock {
            _actions.append((action, service.name))
            return _failure
        }
        if let failure { throw HomebrewCommandError(message: failure) }
    }
}

private func service(_ name: String, running: Bool, prefix: String = "/opt/homebrew", command: String? = nil) -> HomebrewService {
    HomebrewService(
        name: name,
        prefix: prefix,
        status: running ? .started : .none,
        isRunning: running,
        pid: running ? 100 : nil,
        exitCode: nil,
        user: running ? "tester" : nil,
        plistPath: nil,
        command: command,
        logPath: nil,
        errorLogPath: nil
    )
}

@MainActor
final class HomebrewViewModelTests: XCTestCase {
    func testSortsByInstallThenRunningFirstThenByName() {
        let installs = [HomebrewInstallation(prefix: "/opt/homebrew"), HomebrewInstallation(prefix: "/usr/local")]
        let sorted = HomebrewViewModel.sorted([
            service("zeta", running: false),
            service("intel", running: true, prefix: "/usr/local"),
            service("beta", running: true),
            service("alpha", running: false),
        ], installations: installs)

        XCTAssertEqual(sorted.map(\.name), ["beta", "alpha", "zeta", "intel"])
    }

    func testFilterSearchAndCounts() async {
        let brew = FakeHomebrew()
        brew.set(services: [
            service("postgresql@15", running: true, command: "/opt/homebrew/opt/postgresql@15/bin/postgres"),
            service("redis", running: false, command: "/opt/homebrew/opt/redis/bin/redis-server"),
        ])
        let model = HomebrewViewModel(client: brew, activity: ActivityLog())
        await model.refresh()

        XCTAssertEqual(model.count(for: .running), 1)
        XCTAssertEqual(model.count(for: .stopped), 1)

        model.filter = .stopped
        XCTAssertEqual(model.visibleServices.map(\.name), ["redis"])

        model.filter = .all
        model.query = "bin/postgres"
        XCTAssertEqual(model.visibleServices.map(\.name), ["postgresql@15"], "Search matches the command")

        model.query = "nothing"
        XCTAssertTrue(model.isEmptyBecauseOfFilter)
    }

    func testPollingRunsNothingWhileTheWindowIsHidden() async throws {
        let brew = FakeHomebrew()
        let model = HomebrewViewModel(client: brew, activity: ActivityLog())

        let hidden = Task { await model.poll(while: { false }) }
        try await Task.sleep(for: .milliseconds(200))
        hidden.cancel()
        XCTAssertEqual(brew.listings, 0, "No brew command while the window is closed")
        XCTAssertNil(model.listing)

        let shown = Task { await model.poll(while: { true }) }
        try await Task.sleep(for: .milliseconds(200))
        shown.cancel()
        XCTAssertEqual(brew.listings, 1)
        XCTAssertNotNil(model.listing)
    }

    func testAFailedActionStaysOnItsRowAndIsLogged() async {
        let brew = FakeHomebrew()
        let redis = service("redis", running: false)
        brew.set(services: [redis], failure: "Failure while executing")
        let activity = ActivityLog()
        let model = HomebrewViewModel(client: brew, activity: activity)
        await model.refresh()

        await model.perform(.start, on: redis)

        XCTAssertEqual(brew.actions.map(\.0), [.start])
        XCTAssertEqual(brew.actions.map(\.1), ["redis"])
        XCTAssertEqual(model.actionErrors[redis.id], "Failure while executing")
        XCTAssertNil(model.pending[redis.id], "Nothing is left pending once the action ends")
        XCTAssertEqual(activity.events.first?.kind, .failure)
        XCTAssertEqual(activity.events.first?.subject.tagTitle, "redis")

        brew.set(failure: .some(nil))
        await model.perform(.start, on: redis)
        XCTAssertNil(model.actionErrors[redis.id], "A later try clears the old error")
        XCTAssertEqual(activity.events.first?.message, "Started Homebrew service redis.")
        XCTAssertEqual(brew.listings, 3, "Each action refreshes the list straight after")
    }
}
