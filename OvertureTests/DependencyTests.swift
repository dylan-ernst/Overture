import Darwin
import SwiftData
import XCTest
@testable import Overture

// MARK: - The graph, as plain values

final class ServiceGraphTests: XCTestCase {
    private let db = UUID(), api = UUID(), web = UUID(), worker = UUID()

    private func node(_ id: UUID, _ name: String, order: Int, after dependencies: [UUID] = []) -> ServiceGraph.Node {
        ServiceGraph.Node(id: id, name: name, order: order, dependencies: dependencies)
    }

    func testEachServiceComesAfterWhatItWaitsFor() throws {
        // Saved in the "wrong" order on purpose: the web app was added first.
        let graph = ServiceGraph(nodes: [
            node(web, "Web", order: 0, after: [api]),
            node(api, "API", order: 1, after: [db]),
            node(db, "Database", order: 2),
        ])
        XCTAssertEqual(try graph.startOrder(), [db, api, web])
        XCTAssertEqual(graph.stopOrder(), [web, api, db])
    }

    func testServicesThatCouldStartTogetherKeepTheUsersOrder() throws {
        let graph = ServiceGraph(nodes: [
            node(worker, "Worker", order: 3, after: [db]),
            node(api, "API", order: 1, after: [db]),
            node(db, "Database", order: 2),
            node(web, "Web", order: 0),
        ])
        XCTAssertEqual(try graph.startOrder(), [web, db, api, worker])
    }

    func testADiamondStartsTheSharedDependencyOnce() throws {
        let graph = ServiceGraph(nodes: [
            node(db, "Database", order: 0),
            node(api, "API", order: 1, after: [db]),
            node(worker, "Worker", order: 2, after: [db]),
            node(web, "Web", order: 3, after: [api, worker]),
        ])
        XCTAssertEqual(try graph.startOrder(), [db, api, worker, web])
        XCTAssertEqual(graph.dependents(of: db), [api, worker])
    }

    func testOrderingOneServiceBringsOnlyWhatItNeeds() throws {
        let graph = ServiceGraph(nodes: [
            node(db, "Database", order: 0),
            node(api, "API", order: 1, after: [db]),
            node(web, "Web", order: 2, after: [api]),
            node(worker, "Worker", order: 3),
        ])
        XCTAssertEqual(try graph.startOrder(for: [api]), [db, api])
        XCTAssertEqual(graph.withDependencies([web]), [db, api, web])
    }

    func testALoopIsFoundAndNamedInStartOrder() {
        let graph = ServiceGraph(nodes: [
            node(api, "API", order: 0, after: [web]),
            node(web, "Web", order: 1, after: [api]),
        ])
        XCTAssertEqual(graph.cycle()?.path, "API → Web → API")
        XCTAssertThrowsError(try graph.startOrder()) { error in
            XCTAssertTrue(error.localizedDescription.contains("API → Web → API"), error.localizedDescription)
        }
    }

    func testALongerLoopReadsInTheOrderTheServicesWouldStart() {
        // API waits for Database, Database for Worker, Worker for API.
        let graph = ServiceGraph(nodes: [
            node(api, "API", order: 0, after: [db]),
            node(db, "Database", order: 1, after: [worker]),
            node(worker, "Worker", order: 2, after: [api]),
        ])
        // Each name starts before the one after it: Worker → Database → API → Worker.
        let names = graph.cycle()?.names ?? []
        XCTAssertEqual(names.count, 4)
        XCTAssertEqual(names.first, names.last)
        XCTAssertEqual(Set(names), ["API", "Database", "Worker"])
        let start = names.firstIndex(of: "Worker")!
        XCTAssertEqual(names[start + 1], "Database")
    }

    func testAStoredLoopStillStopsEverything() {
        let graph = ServiceGraph(nodes: [
            node(api, "API", order: 0, after: [web]),
            node(web, "Web", order: 1, after: [api]),
        ])
        XCTAssertEqual(Set(graph.stopOrder()), [api, web])
    }

    func testSelfAndUnknownDependenciesAreIgnored() throws {
        let gone = UUID()
        let graph = ServiceGraph(nodes: [
            node(api, "API", order: 0, after: [api, gone, gone]),
        ])
        XCTAssertNil(graph.cycle())
        XCTAssertEqual(graph.dependencies(of: api), [])
        XCTAssertEqual(try graph.startOrder(), [api])
    }
}

// MARK: - The editor's rules

final class ServiceDependencyDraftTests: XCTestCase {
    func testEditingIntoALoopIsAProblem() {
        let api = UUID(), web = UUID()
        var draft = ServiceDraft()
        draft.name = "API"
        draft.command = "npm start"
        draft.serviceID = api
        draft.dependencyIDs = [web]

        let siblings = [ServiceDraft.Sibling(name: "Web", port: nil, id: web, dependencyIDs: [api])]
        let problems = draft.problems(workspaceDirectory: NSTemporaryDirectory(), siblings: siblings)
        XCTAssertEqual(problems, [.dependencyCycle("API → Web → API")])
    }

    func testANewServiceCannotCloseALoop() {
        let web = UUID()
        var draft = ServiceDraft()
        draft.name = "API"
        draft.command = "npm start"
        draft.dependencyIDs = [web]

        let siblings = [ServiceDraft.Sibling(name: "Web", port: nil, id: web)]
        XCTAssertEqual(draft.problems(workspaceDirectory: NSTemporaryDirectory(), siblings: siblings), [])
    }

    func testOnlyServicesStillInTheWorkspaceAreSaved() {
        let web = UUID()
        var draft = ServiceDraft()
        draft.dependencyIDs = [UUID(), web]
        XCTAssertEqual(draft.savedDependencyIDs(siblings: [ServiceDraft.Sibling(name: "Web", port: nil, id: web)]), [web])
    }
}

// MARK: - Saved through the store, read back from disk

final class ServiceDependencyStoreTests: XCTestCase {
    private var storeURL: URL!
    private var folder: URL!

    override func setUpWithError() throws {
        let temp = URL(fileURLWithPath: NSTemporaryDirectory())
        storeURL = temp.appendingPathComponent("overture-deps-\(UUID().uuidString).store")
        folder = temp.appendingPathComponent("overture-deps-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
        }
        try? FileManager.default.removeItem(at: folder)
    }

    @MainActor
    private func openContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([Workspace.self, WorkspaceService.self]),
            configurations: ModelConfiguration(url: storeURL)
        )
    }

    private func draft(_ name: String, after dependencies: [UUID] = []) -> ServiceDraft {
        var draft = ServiceDraft()
        draft.name = name
        draft.command = "npm run \(name.lowercased())"
        draft.dependencyIDs = dependencies
        return draft
    }

    @MainActor
    func testDependenciesRoundTripAndALoopIsRefused() throws {
        var dbID = UUID(), apiID = UUID()
        do {
            let container = try openContainer()
            let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: ActivityLog())
            let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))
            let db = try store.addService(to: workspace, from: draft("Database"))
            let api = try store.addService(to: workspace, from: draft("API", after: [db.serviceID]))
            dbID = db.serviceID
            apiID = api.serviceID

            var loop = ServiceDraft(editing: db)
            loop.dependencyIDs = [api.serviceID]
            XCTAssertThrowsError(try store.updateService(db, from: loop)) { error in
                XCTAssertEqual(error as? WorkspaceStore.StoreError, .invalidService([.dependencyCycle("Database → API → Database")]))
            }
            XCTAssertEqual(db.dependencyIDs, [], "a refused edit changes nothing")
        }

        let services = try openContainer().mainContext.fetch(FetchDescriptor<WorkspaceService>())
        let api = try XCTUnwrap(services.first { $0.serviceID == apiID })
        let db = try XCTUnwrap(services.first { $0.serviceID == dbID })
        XCTAssertEqual(api.dependencyIDs, [dbID])
        XCTAssertEqual(db.dependencyIDs, [])
    }
}

// MARK: - Ordered start and stop, with real processes

/// The real launcher, noting what it launched and signalled, in order.
private final class RecordingLauncher: ServiceLaunching, @unchecked Sendable {
    private let base = SpawnServiceLauncher()
    private let lock = NSLock()
    private var launchedCommands: [String] = []
    private var signalledGroups: [Int32] = []

    var launched: [String] { lock.withLock { launchedCommands } }
    var signalled: [Int32] { lock.withLock { signalledGroups } }

    func launch(_ spec: LaunchSpec) throws -> LaunchedProcess {
        let process = try base.launch(spec)
        lock.withLock { launchedCommands.append(spec.command) }
        return process
    }

    func signal(group: Int32, _ signal: Int32) throws {
        lock.withLock { signalledGroups.append(group) }
        try base.signal(group: group, signal)
    }

    func isGroupAlive(_ group: Int32) -> Bool { base.isGroupAlive(group) }
}

/// A health check the test flips by hand, remembering what it was asked.
@MainActor
private final class HealthAnswers {
    var isHealthy = false
    private(set) var asked: [HealthCheck] = []

    func ask(_ check: HealthCheck) -> Bool {
        asked.append(check)
        return isHealthy
    }
}

@MainActor
final class WorkspaceLifecycleTests: XCTestCase {
    private var container: ModelContainer!
    private var activity: ActivityLog!
    private var settings: AppSettings!
    private var defaultsName: String!
    private var folder: URL!
    private var launcher: RecordingLauncher!
    private var runner: ServiceRunner!
    private var lifecycle: WorkspaceLifecycle!
    private var workspace: Workspace!
    /// Ports the fake readiness check reports as listening.
    private var listening: Set<Int> = []

    override func setUp() async throws {
        container = try ModelContainer(
            for: Workspace.self, WorkspaceService.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        activity = ActivityLog()
        defaultsName = "overture-lifecycle-tests-\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: defaultsName)!)
        // A stop that lands while zsh is still reading .zshrc only works by force quitting.
        settings.forceQuitUnresponsive = true
        let path = NSTemporaryDirectory() + "overture-lifecycle-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        folder = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        listening = []
        launcher = RecordingLauncher()
        runner = ServiceRunner(
            launcher: launcher,
            secrets: MemorySecretStore(),
            settings: settings,
            activity: activity,
            portOwner: { _ in nil },
            gracePeriod: .milliseconds(500)
        )
        lifecycle = WorkspaceLifecycle(
            runner: runner,
            activity: activity,
            isListening: { [unowned self] in self.listening.contains($0) },
            // Generous: a failing command still has to get through zsh's startup (~0.9s,
            // longer under a loaded test run) before it can exit.
            readyTimeout: .seconds(5),
            pollInterval: .milliseconds(50)
        )
        workspace = Workspace(name: "Shop", directoryPath: folder.path)
        container.mainContext.insert(workspace)
    }

    override func tearDown() async throws {
        await runner.stopAll(escalate: true)
        UserDefaults().removePersistentDomain(forName: defaultsName)
        try? FileManager.default.removeItem(at: folder)
    }

    @discardableResult
    private func add(_ name: String, _ command: String, port: Int? = nil, after dependencies: [WorkspaceService] = []) -> WorkspaceService {
        let service = WorkspaceService(
            name: name,
            command: command,
            expectedPort: port,
            startupOrder: workspace.services.count,
            dependencyIDs: dependencies.map(\.serviceID)
        )
        container.mainContext.insert(service)
        service.workspace = workspace
        return service
    }

    private func pid(of service: WorkspaceService) -> Int32? {
        if case .running(let pid, _) = runner.state(of: service) { return pid }
        return nil
    }

    private func eventually(within seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return condition()
    }

    private var messages: [String] { activity.events.map(\.message) }

    func testAWorkspaceStartsInDependencyOrder() async {
        // Added in reverse, so only the dependencies can put them right.
        let web = add("Web", "sleep 63")
        let api = add("API", "sleep 62")
        let db = add("Database", "sleep 61")
        web.dependencyIDs = [api.serviceID]
        api.dependencyIDs = [db.serviceID]

        await lifecycle.startWorkspace(workspace)

        XCTAssertEqual(launcher.launched, ["sleep 61", "sleep 62", "sleep 63"])
        XCTAssertEqual(runner.activeCount, 3)
        XCTAssertTrue(messages.contains("Started the Shop workspace."))
    }

    func testADependentWaitsUntilItsDependencysPortIsListening() async {
        let db = add("Database", "sleep 60", port: 54_001)
        let api = add("API", "sleep 60", after: [db])

        let start = Task { await lifecycle.startWorkspace(workspace) }

        let waiting = await eventually { self.runner.state(of: api) == .waiting(on: "Database") }
        XCTAssertTrue(waiting, String(describing: runner.state(of: api)))
        XCTAssertTrue(runner.isActive(db))
        XCTAssertTrue(lifecycle.isBusy(workspace))
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(runner.isActive(api), "must not start before the port opens")

        listening.insert(54_001)
        await start.value
        XCTAssertTrue(runner.isActive(api))
        XCTAssertFalse(lifecycle.isBusy(workspace))
    }

    func testAFailureSkipsWhatNeedsItAndLeavesTheRestAlone() async {
        let db = add("Database", "echo 'role does not exist' >&2; exit 1", port: 54_002)
        let api = add("API", "sleep 60", after: [db])
        let web = add("Web", "sleep 60", after: [api])
        let docs = add("Docs", "sleep 60")

        await lifecycle.startWorkspace(workspace)

        guard case .exited(.exited(code: 1), _, _) = runner.state(of: db) else {
            return XCTFail("Database: \(String(describing: runner.state(of: db)))")
        }
        XCTAssertEqual(runner.state(of: api), .skipped("Database did not start."))
        XCTAssertEqual(runner.state(of: web), .skipped("Database did not start, and API needs it."))
        XCTAssertTrue(runner.isActive(docs))
        XCTAssertEqual(launcher.launched.count, 2, "only Database and Docs were launched: \(launcher.launched)")
        XCTAssertTrue(messages.contains { $0.hasPrefix("1 of 4 services in Shop are up") }, messages.joined(separator: "\n"))
    }

    func testAPortThatNeverOpensTimesOutAndIsLeftRunning() async {
        let lifecycle = WorkspaceLifecycle(
            runner: runner,
            activity: activity,
            isListening: { _ in false },
            readyTimeout: .seconds(1),
            pollInterval: .milliseconds(50)
        )
        let db = add("Database", "sleep 60", port: 54_003)
        let api = add("API", "sleep 60", after: [db])

        await lifecycle.startWorkspace(workspace)

        XCTAssertTrue(runner.isActive(db), "left running, since it may just be slow")
        XCTAssertEqual(runner.state(of: api), .skipped("Database did not start."))
        XCTAssertTrue(messages.contains { $0.contains("did not open port 54003 within 1 seconds") }, messages.joined(separator: "\n"))
    }

    func testAHealthURLHoldsADependentUntilItAnswers() async {
        let health = HealthAnswers()
        let lifecycle = WorkspaceLifecycle(
            runner: runner,
            activity: activity,
            isListening: { [unowned self] in self.listening.contains($0) },
            isHealthy: { check in health.ask(check) },
            readyTimeout: .seconds(5),
            pollInterval: .milliseconds(50)
        )
        let db = add("Database", "sleep 60", port: 54_005)
        db.healthCheckURL = "http://localhost:54005/health"
        let api = add("API", "sleep 60", after: [db])

        let start = Task { await lifecycle.startWorkspace(workspace) }
        let launched = await eventually { self.runner.isActive(db) }
        XCTAssertTrue(launched)
        listening.insert(54_005)
        let asked = await eventually { !health.asked.isEmpty }
        XCTAssertTrue(asked, "the URL is asked once the port is listening")
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(runner.isActive(api), "a listening port is not enough while the URL does not answer")

        health.isHealthy = true
        await start.value
        XCTAssertTrue(runner.isActive(api))
        XCTAssertEqual(health.asked.first, .http(URL(string: "http://localhost:54005/health")!))
    }

    func testAPortAlreadyHeldStillHasToAnswerItsHealthURL() async {
        let lifecycle = WorkspaceLifecycle(
            runner: runner,
            activity: activity,
            isListening: { _ in true },
            isHealthy: { _ in false },
            readyTimeout: .seconds(1),
            pollInterval: .milliseconds(50)
        )
        let db = add("Database", "sleep 68", port: 54_007)
        db.healthCheckURL = "http://localhost:54007/health"
        let api = add("API", "sleep 69", after: [db])

        await lifecycle.startWorkspace(workspace)

        XCTAssertEqual(launcher.launched, [], "the held port is not started over, and the API never got its turn")
        XCTAssertEqual(runner.state(of: api), .skipped("Database did not start."))
        XCTAssertTrue(messages.contains { $0.contains("did not answer its health check at http://localhost:54007/health within 1 seconds. Anything that needs it") }, messages.joined(separator: "\n"))
        XCTAssertFalse(messages.contains { $0.contains("counts as up") })
    }

    func testAHealthURLThatNeverAnswersTimesOutAndSaysSo() async {
        let lifecycle = WorkspaceLifecycle(
            runner: runner,
            activity: activity,
            isListening: { _ in true },
            isHealthy: { _ in false },
            readyTimeout: .seconds(1),
            pollInterval: .milliseconds(50)
        )
        let db = add("Database", "sleep 60")
        db.healthCheckURL = "http://localhost:54006/health"
        let api = add("API", "sleep 60", after: [db])

        await lifecycle.startWorkspace(workspace)

        XCTAssertTrue(runner.isActive(db), "left running, since it may just be slow")
        XCTAssertEqual(runner.state(of: api), .skipped("Database did not start."))
        XCTAssertTrue(messages.contains { $0.contains("did not answer its health check at http://localhost:54006/health within 1 seconds") }, messages.joined(separator: "\n"))
    }

    func testAPortAlreadyListeningCountsAsUp() async {
        listening.insert(54_004)
        let db = add("Database", "sleep 66", port: 54_004)
        let api = add("API", "sleep 67", after: [db])

        await lifecycle.startWorkspace(workspace)

        XCTAssertEqual(launcher.launched, ["sleep 67"])
        XCTAssertNil(runner.state(of: db), "no waiting mark is left behind")
        XCTAssertTrue(runner.isActive(api))
        XCTAssertTrue(messages.contains { $0.contains("port 54004 is already listening") })
    }

    func testAStoredLoopStartsNothingAndSaysWhy() async {
        let api = add("API", "sleep 60")
        let web = add("Web", "sleep 60", after: [api])
        api.dependencyIDs = [web.serviceID]

        await lifecycle.startWorkspace(workspace)

        XCTAssertEqual(launcher.launched, [])
        XCTAssertTrue(messages.first?.contains("API → Web → API") ?? false, messages.first ?? "")
    }

    func testStartingOneServiceBringsUpOnlyWhatItNeeds() async {
        let db = add("Database", "sleep 71")
        let api = add("API", "sleep 72", after: [db])
        add("Web", "sleep 73", after: [api])
        add("Docs", "sleep 74")

        await lifecycle.start(api)

        XCTAssertEqual(launcher.launched, ["sleep 71", "sleep 72"])
    }

    func testTheClickedServiceStillReportsATakenPort() async {
        // A dependency may be satisfied by someone else's listener; the clicked service may not.
        let runner = ServiceRunner(
            launcher: launcher,
            secrets: MemorySecretStore(),
            settings: settings,
            activity: activity,
            portOwner: { $0 == 54_005 ? "Someone Else, pid 4242" : nil }
        )
        let lifecycle = WorkspaceLifecycle(runner: runner, activity: activity, isListening: { $0 == 54_005 })
        let web = add("Web", "sleep 60", port: 54_005)

        await lifecycle.start(web)

        guard case .failedToStart(let message) = runner.state(of: web) else {
            return XCTFail(String(describing: runner.state(of: web)))
        }
        XCTAssertTrue(message.contains("Someone Else, pid 4242"), message)
    }

    func testStoppingAWorkspaceStopsDependentsFirst() async {
        let db = add("Database", "sleep 60")
        let api = add("API", "sleep 60", after: [db])
        let web = add("Web", "sleep 60", after: [api])
        await lifecycle.startWorkspace(workspace)
        guard let dbPID = pid(of: db), let apiPID = pid(of: api), let webPID = pid(of: web) else {
            return XCTFail("Not all running")
        }

        await lifecycle.stopWorkspace(workspace)

        XCTAssertEqual(runner.activeCount, 0)
        var firstSignal: [Int32] = []
        for group in launcher.signalled where !firstSignal.contains(group) { firstSignal.append(group) }
        XCTAssertEqual(firstSignal, [webPID, apiPID, dbPID])
    }

    func testRestartingAWorkspaceGivesEveryServiceANewProcess() async {
        let db = add("Database", "sleep 60")
        let api = add("API", "sleep 60", after: [db])
        await lifecycle.startWorkspace(workspace)
        let before = [pid(of: db), pid(of: api)]

        await lifecycle.restartWorkspace(workspace)

        let after = [pid(of: db), pid(of: api)]
        XCTAssertTrue(after.allSatisfy { $0 != nil }, String(describing: after))
        XCTAssertNotEqual(before[0], after[0])
        XCTAssertNotEqual(before[1], after[1])
    }

    func testRestartingOneServiceLeavesWhatNeedsItRunning() async {
        let db = add("Database", "sleep 60")
        let api = add("API", "sleep 60", after: [db])
        await lifecycle.startWorkspace(workspace)
        let dbBefore = pid(of: db), apiBefore = pid(of: api)

        await lifecycle.restart(db)

        XCTAssertNotNil(pid(of: db))
        XCTAssertNotEqual(pid(of: db), dbBefore)
        XCTAssertEqual(pid(of: api), apiBefore)
    }
}
