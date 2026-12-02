import SwiftData
import XCTest
@testable import Overture

/// The Logs screen: filter tabs, search, pausing, export, and that the code recording
/// events tags them with what they were about.
@MainActor
final class LogsTests: XCTestCase {
    private let lift = ActivityProject(
        name: "Lift", directoryPath: "/tmp/Lift", symbolName: "dumbbell", tone: .blue, prefersSymbol: true
    )

    /// One event of every subject, oldest first.
    private func seededLog() -> ActivityLog {
        let log = ActivityLog()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        log.record(.info, "Found 2 development services.", about: .system, at: start)
        log.record(.success, "Created the Lift workspace.", about: .workspace, at: start.addingTimeInterval(1))
        log.record(.success, "Started Web in Lift, pid 42.", about: .service(lift), at: start.addingTimeInterval(2))
        log.record(.warning, "Port 5173 is held by Vite and node.", about: .port(5173), at: start.addingTimeInterval(3))
        log.record(.failure, "Copied project path.", about: .service(nil), at: start.addingTimeInterval(4))
        return log
    }

    // MARK: Filter and search

    func testEachTabShowsOnlyItsSubjectAndSystemOnlyUnderAll() {
        let model = LogsViewModel(activity: seededLog())

        XCTAssertEqual(model.visibleEvents.count, 5)
        model.filter = .services
        XCTAssertEqual(model.visibleEvents.map(\.message), ["Copied project path.", "Started Web in Lift, pid 42."])
        model.filter = .ports
        XCTAssertEqual(model.visibleEvents.map(\.message), ["Port 5173 is held by Vite and node."])
        model.filter = .projects
        XCTAssertEqual(model.visibleEvents.map(\.message), ["Created the Lift workspace."])
    }

    func testSearchMatchesTheTagAsWellAsTheMessage() {
        let model = LogsViewModel(activity: seededLog())

        model.query = "  port 5173 "
        XCTAssertEqual(model.visibleEvents.map(\.message), ["Port 5173 is held by Vite and node."])

        // "Copied project path." matches only through its "Service" pill.
        model.query = "service"
        XCTAssertEqual(model.visibleEvents.map(\.message), ["Copied project path.", "Found 2 development services."])

        model.filter = .projects
        model.query = "pid"
        XCTAssertTrue(model.visibleEvents.isEmpty)
        XCTAssertTrue(model.isEmptyBecauseOfFilter)
    }

    func testTagTitles() {
        XCTAssertEqual(ActivitySubject.system.tagTitle, "System")
        XCTAssertEqual(ActivitySubject.port(50234).tagTitle, "Port 50234")
        XCTAssertEqual(ActivitySubject.service(nil).tagTitle, "Service")
        XCTAssertEqual(ActivitySubject.service(lift).tagTitle, "Lift")
        XCTAssertEqual(ActivitySubject.workspace.tagTitle, "Workspace")
    }

    // MARK: Live and paused

    func testPausingFreezesTheListAndCountsWhatArrives() {
        let log = seededLog()
        let model = LogsViewModel(activity: log)

        model.toggleLive()
        XCTAssertFalse(model.isLive)
        log.record(.info, "Stopped Web in Lift.", about: .service(lift))
        log.record(.info, "Vite on port 5173 stopped listening.", about: .port(5173))

        XCTAssertEqual(model.visibleEvents.count, 5, "the paused list does not move")
        XCTAssertEqual(model.newWhilePaused, 2)

        model.toggleLive()
        XCTAssertTrue(model.isLive)
        XCTAssertEqual(model.newWhilePaused, 0)
        XCTAssertEqual(model.visibleEvents.first?.message, "Vite on port 5173 stopped listening.")
    }

    func testPausingAnEmptyLogCountsEverythingAfter() {
        let log = ActivityLog()
        let model = LogsViewModel(activity: log)
        model.toggleLive()
        log.record(.info, "One")
        XCTAssertEqual(model.newWhilePaused, 1)
        XCTAssertTrue(model.visibleEvents.isEmpty)
    }

    func testClearingWhilePausedEmptiesBothAndKeepsCounting() {
        let log = seededLog()
        let model = LogsViewModel(activity: log)
        model.toggleLive()
        model.clear()

        XCTAssertTrue(log.events.isEmpty, "the shared log is cleared, so the Overview empties too")
        XCTAssertTrue(model.visibleEvents.isEmpty)
        XCTAssertFalse(model.hasAnyEvents)
        log.record(.info, "Later")
        XCTAssertEqual(model.newWhilePaused, 1)
    }

    func testTheLogKeepsFiveHundredAndDropsTheOldest() {
        let log = ActivityLog()
        for index in 0..<520 { log.record(.info, "Event \(index)") }
        XCTAssertEqual(log.events.count, 500)
        XCTAssertEqual(log.events.first?.message, "Event 519")
        XCTAssertEqual(log.events.last?.message, "Event 20")
    }

    // MARK: Export

    func testExportIsOldestFirstOneLinePerEvent() throws {
        let model = LogsViewModel(activity: seededLog())
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))

        XCTAssertEqual(model.exportText(timeZone: utc), """
        2027-01-15 08:00:00  INFO     [System]  Found 2 development services.
        2027-01-15 08:00:01  OK       [Workspace]  Created the Lift workspace.
        2027-01-15 08:00:02  OK       [Lift]  Started Web in Lift, pid 42.
        2027-01-15 08:00:03  WARNING  [Port 5173]  Port 5173 is held by Vite and node.
        2027-01-15 08:00:04  ERROR    [Service]  Copied project path.

        """)
    }

    func testExportFollowsTheFilter() throws {
        let model = LogsViewModel(activity: seededLog())
        model.filter = .ports
        let lines = model.exportText(timeZone: try XCTUnwrap(TimeZone(identifier: "UTC")))
            .split(separator: "\n")
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasSuffix("Port 5173 is held by Vite and node."))
    }

    func testExportOfNothingIsEmpty() {
        XCTAssertEqual(LogExport.text(for: []), "")
    }

    func testSuggestedFileNameHasNoColons() throws {
        let name = LogExport.suggestedFileName(
            at: Date(timeIntervalSince1970: 1_800_000_000),
            timeZone: try XCTUnwrap(TimeZone(identifier: "UTC"))
        )
        XCTAssertEqual(name, "Overture Activity 2027-01-15 08.00.log")
    }

    /// Written to a real file and read back, so the round trip is proven, not just the string.
    func testExportRoundTripsThroughAFile() throws {
        let text = LogsViewModel(activity: seededLog()).exportText()
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("overture-logs-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: url) }

        try text.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), text)
        XCTAssertEqual(text.split(separator: "\n").count, 5)
    }

    // MARK: Subjects recorded by the real code

    func testWorkspaceChangesAreFiledUnderProjects() throws {
        let folder = NSTemporaryDirectory() + "overture-logs-ws-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }

        let container = try ModelContainer(
            for: Workspace.self, WorkspaceService.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let activity = ActivityLog()
        let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: activity)
        try store.create(from: WorkspaceDraft(folder: folder, tone: .green))

        XCTAssertEqual(activity.events.first?.subject, .workspace)
        XCTAssertEqual(activity.events.first?.subject.category, .projects)
    }

    func testAWorkspaceServiceIsTaggedWithItsWorkspace() throws {
        // A relationship can only be set on models that live in a container.
        let container = try ModelContainer(
            for: Workspace.self, WorkspaceService.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let workspace = Workspace(name: "Mint Theory", directoryPath: "/tmp/Mint-Theory", symbolName: "music.note", tone: .purple)
        let service = WorkspaceService(name: "Web", command: "npm run dev")
        container.mainContext.insert(workspace)
        container.mainContext.insert(service)
        service.workspace = workspace

        guard case .service(let project?) = ServiceRunner.subject(for: service) else {
            return XCTFail("expected a project on the subject")
        }
        XCTAssertEqual(project.name, "Mint Theory")
        XCTAssertEqual(project.directoryPath, "/tmp/Mint-Theory")
        XCTAssertEqual(project.symbolName, "music.note")
        XCTAssertEqual(project.tone, .purple)
    }

    func testARunningServiceIsTaggedWithItsResolvedProject() {
        let project = ProjectLocation(root: "/tmp/Mint-Theory", workingDirectory: "/tmp/Mint-Theory", marker: "package.json")
        let service = DevService(
            port: 5173, networkProtocol: .tcp, addresses: ["127.0.0.1"], pid: 1,
            fallbackProcessName: "node", process: nil, framework: .vite, project: project
        )
        XCTAssertEqual(ActivityProject(service: service)?.name, "Mint Theory")

        let bare = DevService(
            port: 5173, networkProtocol: .tcp, addresses: ["127.0.0.1"], pid: 1,
            fallbackProcessName: "node", process: nil, framework: .vite, project: nil
        )
        XCTAssertNil(ActivityProject(service: bare))
    }
}
