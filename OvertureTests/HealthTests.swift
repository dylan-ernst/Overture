import Darwin
import SwiftData
import XCTest
@testable import Overture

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

// MARK: - Health check rules, as plain values

final class HealthCheckTests: XCTestCase {
    func testOnlyLoopbackHttpURLsAreAccepted() {
        for good in ["http://localhost:3000/health", "https://localhost/", "http://127.0.0.1:8000", "http://127.4.5.6/ok", "http://[::1]:5173/", "http://app.localhost:3000"] {
            guard case .success = HealthCheck.parseURL(good) else { return XCTFail("\(good) should be accepted") }
        }
        XCTAssertEqual(HealthCheck.parseURL("http://example.com/health"), .failure(.notLocal))
        XCTAssertEqual(HealthCheck.parseURL("http://192.168.1.10:3000"), .failure(.notLocal))
        XCTAssertEqual(HealthCheck.parseURL("http://localhost.evil.com"), .failure(.notLocal))
        XCTAssertEqual(HealthCheck.parseURL("http://128.0.0.1"), .failure(.notLocal))
        XCTAssertEqual(HealthCheck.parseURL("ftp://localhost/file"), .failure(.notAURL))
        XCTAssertEqual(HealthCheck.parseURL("localhost:3000"), .failure(.notAURL))
        XCTAssertEqual(HealthCheck.parseURL("not a url"), .failure(.notAURL))
    }

    func testTheURLWinsAndThePortIsTheFallback() {
        let url = URL(string: "http://localhost:3000/health")!
        XCTAssertEqual(HealthCheck(urlText: url.absoluteString, port: 3000), .http(url))
        XCTAssertEqual(HealthCheck(urlText: nil, port: 3000), .tcp(port: 3000))
        XCTAssertEqual(HealthCheck(urlText: "http://example.com", port: 3000), .tcp(port: 3000), "a stored URL off the machine is never used")
        XCTAssertNil(HealthCheck(urlText: nil, port: nil))
    }

    func testTheEditorRefusesAHealthURLOffTheMachine() {
        var draft = ServiceDraft()
        draft.name = "Web"
        draft.command = "npm run dev"

        draft.healthCheckText = "http://example.com/health"
        XCTAssertEqual(draft.problems(workspaceDirectory: "/tmp", siblings: []), [.healthCheckNotLocal])
        draft.healthCheckText = "localhost:3000"
        XCTAssertEqual(draft.problems(workspaceDirectory: "/tmp", siblings: []), [.healthCheckNotAURL])
        draft.healthCheckText = "  http://localhost:3000/health  "
        XCTAssertEqual(draft.problems(workspaceDirectory: "/tmp", siblings: []), [])
        XCTAssertEqual(draft.healthCheckURL, "http://localhost:3000/health")
        draft.healthCheckText = "   "
        XCTAssertNil(draft.healthCheckURL, "blank is saved as no URL")
    }
}

// MARK: - The health URL, written to a real store file and read back

final class HealthCheckStoreTests: XCTestCase {
    private var storeURL: URL!
    private var folder: URL!
    private let schema = Schema([Workspace.self, WorkspaceService.self])

    override func setUpWithError() throws {
        let temp = URL(fileURLWithPath: NSTemporaryDirectory())
        storeURL = temp.appendingPathComponent("overture-health-\(UUID().uuidString).store")
        folder = temp.appendingPathComponent("overture-health-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
        }
        try? FileManager.default.removeItem(at: folder)
    }

    @MainActor
    func testAHealthURLRoundTripsAndCanBeCleared() throws {
        do {
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
            let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: ActivityLog())
            let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))
            var draft = ServiceDraft()
            draft.name = "API"
            draft.command = "npm run dev"
            draft.portText = "4000"
            draft.healthCheckText = "http://localhost:4000/health"
            try store.addService(to: workspace, from: draft)
        }

        let reopened = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
        let saved = try XCTUnwrap(try reopened.mainContext.fetch(FetchDescriptor<WorkspaceService>()).first)
        XCTAssertEqual(saved.healthCheckURL, "http://localhost:4000/health")
        XCTAssertEqual(ServiceDraft(editing: saved).healthCheckText, "http://localhost:4000/health", "the editor loads it back")

        let store = WorkspaceStore(context: reopened.mainContext, secrets: MemorySecretStore(), activity: ActivityLog())
        var cleared = ServiceDraft(editing: saved)
        cleared.healthCheckText = ""
        try store.updateService(saved, from: cleared)

        let again = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
        let updated = try XCTUnwrap(try again.mainContext.fetch(FetchDescriptor<WorkspaceService>()).first)
        XCTAssertNil(updated.healthCheckURL)
    }
}

// MARK: - The prober, against real loopback sockets

/// A tiny HTTP server on 127.0.0.1 that answers every connection with one fixed response.
/// `accepts: false` listens without ever answering, which is what a hung server looks like.
private final class LoopbackServer: @unchecked Sendable {
    let port: Int
    private let socketFD: Int32

    init(response: String? = "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") throws {
        socketFD = try Self.boundSocket()
        port = Self.port(of: socketFD)
        guard listen(socketFD, 8) == 0 else { throw POSIXError(.EADDRINUSE) }
        guard let response else { return }

        let fd = socketFD
        Thread.detachNewThread {
            // Bounded: no test makes anywhere near this many requests.
            for _ in 0..<64 {
                let client = accept(fd, nil, nil)
                guard client >= 0 else { return }
                var buffer = [UInt8](repeating: 0, count: 2048)
                _ = read(client, &buffer, buffer.count)
                _ = response.withCString { write(client, $0, strlen($0)) }
                Darwin.close(client)
            }
        }
    }

    func close() {
        shutdown(socketFD, SHUT_RDWR)
        Darwin.close(socketFD)
    }

    /// A port that was free a moment ago and has nothing listening on it.
    static func closedPort() throws -> Int {
        let fd = try boundSocket()
        defer { Darwin.close(fd) }
        return port(of: fd)
    }

    private static func boundSocket() throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EMFILE) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else {
            Darwin.close(fd)
            throw POSIXError(.EADDRINUSE)
        }
        return fd
    }

    private static func port(of fd: Int32) -> Int {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        return Int(UInt16(bigEndian: address.sin_port))
    }
}

final class HealthProberTests: XCTestCase {
    private let prober = HealthProber(timeout: .milliseconds(800))

    func testAListeningPortIsHealthy() async throws {
        let server = try LoopbackServer()
        defer { server.close() }
        let status = await prober.probe(.tcp(port: server.port))
        XCTAssertTrue(status.isHealthy, status.detail)
        XCTAssertTrue(status.detail.contains("accepted a connection"), status.detail)
    }

    func testAClosedPortIsUnhealthyAndSaysWhy() async throws {
        let status = await prober.probe(.tcp(port: try LoopbackServer.closedPort()))
        XCTAssertFalse(status.isHealthy)
        XCTAssertTrue(status.detail.localizedCaseInsensitiveContains("refused"), status.detail)
    }

    func testA200IsHealthyAndA503IsNot() async throws {
        let ok = try LoopbackServer()
        defer { ok.close() }
        let okStatus = await prober.probe(.http(URL(string: "http://127.0.0.1:\(ok.port)/health")!))
        XCTAssertTrue(okStatus.isHealthy, okStatus.detail)
        XCTAssertTrue(okStatus.detail.hasPrefix("HTTP 200 in"), okStatus.detail)

        let down = try LoopbackServer(response: "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        defer { down.close() }
        let downStatus = await prober.probe(.http(URL(string: "http://127.0.0.1:\(down.port)/health")!))
        XCTAssertEqual(downStatus, .unhealthy("HTTP 503"))
    }

    func testARedirectCountsAsAnsweringAndIsNotFollowed() async throws {
        // Followed, this would reach example.com and come back as its status, not 302.
        let server = try LoopbackServer(response: "HTTP/1.1 302 Found\r\nLocation: http://example.com/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        defer { server.close() }
        let status = await prober.probe(.http(URL(string: "http://localhost:\(server.port)/")!))
        XCTAssertTrue(status.isHealthy, status.detail)
        XCTAssertTrue(status.detail.hasPrefix("HTTP 302"), status.detail)
    }

    func testAURLOffTheMachineIsNeverRequested() async {
        let status = await prober.probe(.http(URL(string: "http://example.com/health")!))
        XCTAssertFalse(status.isHealthy)
        XCTAssertTrue(status.detail.contains("not on this machine"), status.detail)
    }

    func testAHungServerCostsOneTimeoutNotAStuckCheck() async throws {
        let server = try LoopbackServer(response: nil)
        defer { server.close() }
        let started = Date()
        let status = await prober.probe(.http(URL(string: "http://127.0.0.1:\(server.port)/")!))
        XCTAssertFalse(status.isHealthy)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3, "bounded by the timeout: \(status.detail)")
    }
}

// MARK: - The monitor, over real processes and a scripted prober

/// Answers with the queued statuses in order and counts how often it was asked.
private actor ScriptedProber: HealthProbing {
    private var answers: [HealthStatus]
    private(set) var calls = 0

    init(_ answers: [HealthStatus]) {
        self.answers = answers
    }

    func probe(_ check: HealthCheck) async -> HealthStatus {
        calls += 1
        return answers.isEmpty ? .unhealthy("no scripted answer") : answers.removeFirst()
    }
}

@MainActor
final class HealthMonitorTests: XCTestCase {
    private var container: ModelContainer!
    private var activity: ActivityLog!
    private var defaultsName: String!
    private var folder: URL!
    private var runner: ServiceRunner!
    private var reads = 0

    override func setUp() async throws {
        container = try ModelContainer(
            for: Workspace.self, WorkspaceService.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        activity = ActivityLog()
        defaultsName = "overture-health-tests-\(UUID().uuidString)"
        let settings = AppSettings(defaults: UserDefaults(suiteName: defaultsName)!)
        settings.forceQuitUnresponsive = true
        let path = NSTemporaryDirectory() + "overture-health-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        folder = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        runner = ServiceRunner(
            launcher: SpawnServiceLauncher(),
            secrets: MemorySecretStore(),
            settings: settings,
            activity: activity,
            portOwner: { _ in nil },
            gracePeriod: .milliseconds(500)
        )
        reads = 0
    }

    override func tearDown() async throws {
        await runner.stopAll(escalate: true)
        UserDefaults().removePersistentDomain(forName: defaultsName)
        try? FileManager.default.removeItem(at: folder)
    }

    private func service(_ name: String, port: Int?) -> WorkspaceService {
        let workspace = Workspace(name: "Shop", directoryPath: folder.path)
        let service = WorkspaceService(name: name, command: "sleep 60", expectedPort: port)
        container.mainContext.insert(workspace)
        container.mainContext.insert(service)
        service.workspace = workspace
        return service
    }

    private func monitor(_ prober: ScriptedProber, services: [WorkspaceService]) -> HealthMonitor {
        HealthMonitor(runner: runner, prober: prober, activity: activity, services: { [unowned self] in
            self.reads += 1
            return services
        })
    }

    private var messages: [String] { activity.events.map(\.message) }

    func testNothingRunningMeansNothingIsReadOrProbed() async {
        let prober = ScriptedProber([])
        let monitor = monitor(prober, services: [service("API", port: 4000)])
        await monitor.checkNow()
        let calls = await prober.calls
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(reads, 0, "an idle tick does not even read the store")
        XCTAssertTrue(monitor.statuses.isEmpty)
    }

    func testOnlyAChangeAfterAPassIsReported() async {
        let api = service("API", port: 54_200)
        let prober = ScriptedProber([
            .unhealthy("Connection refused"),
            .healthy("Port 54200 accepted a connection in 1 ms"),
            .unhealthy("Connection refused"),
            .healthy("Port 54200 accepted a connection in 1 ms"),
        ])
        let monitor = monitor(prober, services: [api])
        runner.start(api)
        let before = messages.count

        await monitor.checkNow()
        XCTAssertEqual(monitor.status(of: api), .unhealthy("Connection refused"))
        XCTAssertEqual(messages.count, before, "still booting is not worth a message")

        await monitor.checkNow()
        XCTAssertEqual(monitor.status(of: api)?.isHealthy, true)
        XCTAssertEqual(messages.count, before)

        await monitor.checkNow()
        XCTAssertEqual(messages.first, "API in Shop stopped answering its health check at port 54200: Connection refused")

        await monitor.checkNow()
        XCTAssertEqual(messages.first, "API in Shop is answering its health check again.")
    }

    func testAStoppedServiceLosesItsStatusAndIsNotProbed() async {
        let api = service("API", port: 54_201)
        let prober = ScriptedProber([.healthy("ok"), .healthy("ok")])
        let monitor = monitor(prober, services: [api])
        runner.start(api)

        await monitor.checkNow()
        XCTAssertEqual(monitor.status(of: api), .healthy("ok"))

        await runner.stop(api.serviceID)
        let stopped = await eventually { !self.runner.isActive(api) }
        XCTAssertTrue(stopped)
        await monitor.checkNow()
        XCTAssertNil(monitor.status(of: api))
        let calls = await prober.calls
        XCTAssertEqual(calls, 1)
    }

    func testAServiceWithNeitherPortNorURLIsNotChecked() async {
        let worker = service("Worker", port: nil)
        let prober = ScriptedProber([.healthy("ok")])
        let monitor = monitor(prober, services: [worker])
        runner.start(worker)

        await monitor.checkNow()
        let calls = await prober.calls
        XCTAssertEqual(calls, 0)
        XCTAssertNil(monitor.status(of: worker))
    }
}

// MARK: - Resource roll up

final class ResourceUsageTests: XCTestCase {
    private func process(_ pid: Int32, group: Int32, cpu: Double, megabytes: UInt64) -> SystemProcess {
        SystemProcess(
            pid: pid, parentPID: 1, user: "dylan", cpuPercent: cpu,
            residentMemoryBytes: megabytes * 1024 * 1024, uptime: 10,
            executablePath: "/bin/zsh", commandLine: "zsh", processGroup: group
        )
    }

    func testEveryProcessInAServicesGroupCountsTowardIt() {
        let web = UUID(), api = UUID(), idle = UUID()
        let usage = ResourceUsage.perService(
            groups: [web: 100, api: 200, idle: 300],
            processes: [
                process(100, group: 100, cpu: 0, megabytes: 4),     // the shell
                process(101, group: 100, cpu: 12.5, megabytes: 180), // the node server it started
                process(102, group: 100, cpu: 1.5, megabytes: 40),
                process(200, group: 200, cpu: 3, megabytes: 60),
                process(500, group: 500, cpu: 90, megabytes: 900),  // not Overture's
                process(600, group: 0, cpu: 50, megabytes: 500),    // group unknown
            ]
        )

        XCTAssertEqual(usage[web], ResourceUsage(cpuPercent: 14, memoryBytes: 224 * 1024 * 1024, processCount: 3))
        XCTAssertEqual(usage[api]?.processCount, 1)
        XCTAssertNil(usage[idle], "a service with nothing in the scan yet is left out, not shown as zero")
        XCTAssertEqual(usage.count, 2)

        let workspace = ResourceUsage.total(of: [web, api, idle], in: usage)
        XCTAssertEqual(workspace?.cpuPercent, 17)
        XCTAssertEqual(workspace?.processCount, 4)
        XCTAssertNil(ResourceUsage.total(of: [idle], in: usage))
    }

    /// The whole path for real: a service launched by the runner, children and all, found in
    /// a live `ps` read by its process group.
    @MainActor
    func testARealServiceAndItsChildrenAreFoundByTheirGroup() async throws {
        let container = try ModelContainer(
            for: Workspace.self, WorkspaceService.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let defaultsName = "overture-usage-tests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: defaultsName) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: defaultsName)!)
        settings.forceQuitUnresponsive = true
        let runner = ServiceRunner(
            launcher: SpawnServiceLauncher(),
            secrets: MemorySecretStore(),
            settings: settings,
            activity: ActivityLog(),
            portOwner: { _ in nil },
            gracePeriod: .milliseconds(500)
        )
        let workspace = Workspace(name: "Shop", directoryPath: NSTemporaryDirectory())
        let service = WorkspaceService(name: "Workers", command: "sleep 61 & sleep 62 & wait")
        container.mainContext.insert(workspace)
        container.mainContext.insert(service)
        service.workspace = workspace

        runner.start(service)
        let group = try XCTUnwrap(runner.processGroups[service.serviceID])
        let inspector = PSProcessInspector(runner: SystemCommandRunner())

        var usage: ResourceUsage?
        let found = try await eventually {
            let processes = try await inspector.runningProcesses()
            usage = ResourceUsage.perService(groups: runner.processGroups, processes: Array(processes.values))[service.serviceID]
            return (usage?.processCount ?? 0) >= 3
        }
        await runner.stopAll(escalate: true)

        XCTAssertTrue(found, "the shell and both sleeps should be in group \(group): \(String(describing: usage))")
        XCTAssertGreaterThan(usage?.memoryBytes ?? 0, 0)
        XCTAssertNil(runner.processGroups[service.serviceID], "a stopped service has no group to count")
    }
}
