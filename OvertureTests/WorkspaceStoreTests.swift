import SwiftData
import XCTest
@testable import Overture

/// The editor's rules, checked against real folders on disk.
final class WorkspaceDraftTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("overture-draft-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Mint-Theory"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("GymTracker"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root.appendingPathComponent("notes.txt").path, contents: Data())
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func path(_ name: String) -> String { root.appendingPathComponent(name).path }

    func testChoosingAFolderNamesTheWorkspaceAfterIt() {
        var draft = WorkspaceDraft()
        draft.chooseFolder(path("Mint-Theory"))
        XCTAssertEqual(draft.name, "Mint Theory")

        // Still the suggestion, so a different folder renames it.
        draft.chooseFolder(path("GymTracker"))
        XCTAssertEqual(draft.name, "GymTracker")
    }

    func testANameTheUserTypedSurvivesChoosingAnotherFolder() {
        var draft = WorkspaceDraft(folder: path("Mint-Theory"), tone: .blue)
        draft.name = "Theory App"
        draft.chooseFolder(path("GymTracker"))
        XCTAssertEqual(draft.name, "Theory App")
    }

    func testEditingKeepsTheSavedNameWhenTheFolderChanges() {
        let workspace = Workspace(name: "Mint Theory", directoryPath: path("Mint-Theory"))
        var draft = WorkspaceDraft(editing: workspace)
        draft.chooseFolder(path("GymTracker"))
        XCTAssertEqual(draft.name, "Mint Theory")
    }

    func testAValidDraftHasNoProblems() {
        let draft = WorkspaceDraft(folder: path("Mint-Theory"), tone: .blue)
        XCTAssertEqual(draft.problems(otherFolders: [:]), [])
    }

    func testBlankNameAndFolderAreBothReported() {
        var draft = WorkspaceDraft()
        draft.name = "   "
        XCTAssertEqual(draft.problems(otherFolders: [:]), [.missingName, .missingFolder])
    }

    func testFolderMustExistAndBeAFolder() {
        var draft = WorkspaceDraft(folder: path("does-not-exist"), tone: .blue)
        XCTAssertEqual(draft.problems(otherFolders: [:]), [.folderNotFound])

        draft.chooseFolder(path("notes.txt"))
        XCTAssertEqual(draft.problems(otherFolders: [:]), [.notAFolder])

        draft.chooseFolder("relative/path")
        XCTAssertEqual(draft.problems(otherFolders: [:]), [.folderNotAbsolute])
    }

    func testAFolderBelongsToOneWorkspaceHoweverItIsTyped() {
        let draft = WorkspaceDraft(folder: path("Mint-Theory") + "/../Mint-Theory/", tone: .blue)
        XCTAssertEqual(draft.directoryPath, path("Mint-Theory"))
        XCTAssertEqual(
            draft.problems(otherFolders: [path("Mint-Theory"): "Mint Theory"]),
            [.folderInUse(by: "Mint Theory")]
        )
    }

    func testTildeIsExpanded() {
        XCTAssertEqual(WorkspaceDraft.normalize("~/Developer"), NSHomeDirectory() + "/Developer")
        XCTAssertEqual(WorkspaceDraft.normalize("  "), "")
    }

    func testNewWorkspacesStartOnAColorNobodyUsesYet() {
        XCTAssertEqual(WorkspaceAppearance.nextTone(after: []), .blue)
        XCTAssertEqual(WorkspaceAppearance.nextTone(after: [.blue, .teal]), .green)
        XCTAssertFalse(WorkspaceAppearance.tones.contains(.gray))
        // Every color taken: wrap round rather than fail.
        XCTAssertTrue(WorkspaceAppearance.tones.contains(WorkspaceAppearance.nextTone(after: WorkspaceAppearance.tones)))
    }
}

/// Every write proven by reopening the store file, not by reading the same context back.
final class WorkspaceStoreTests: XCTestCase {
    private var storeURL: URL!
    private var projectsRoot: URL!
    private let schema = Schema([Workspace.self, WorkspaceService.self])

    override func setUpWithError() throws {
        let temp = URL(fileURLWithPath: NSTemporaryDirectory())
        storeURL = temp.appendingPathComponent("overture-store-\(UUID().uuidString).store")
        projectsRoot = temp.appendingPathComponent("overture-projects-\(UUID().uuidString)")
        for name in ["Mint-Theory", "Lift"] {
            try FileManager.default.createDirectory(at: projectsRoot.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
        }
        try? FileManager.default.removeItem(at: projectsRoot)
    }

    private func folder(_ name: String) -> String { projectsRoot.appendingPathComponent(name).path }

    @MainActor
    private func openContainer() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
    }

    @MainActor
    private func reopenedWorkspaces() throws -> [Workspace] {
        try openContainer().mainContext.fetch(FetchDescriptor<Workspace>()).sorted { $0.createdAt < $1.createdAt }
    }

    @MainActor
    func testCreateIsWrittenToDisk() throws {
        let activity = ActivityLog()
        do {
            let container = try openContainer()
            let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: activity)
            var draft = WorkspaceDraft(folder: folder("Mint-Theory"), tone: .purple)
            draft.symbolName = "music.note"
            draft.name = "  Mint Theory  "
            try store.create(from: draft)
        }

        let saved = try reopenedWorkspaces()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].name, "Mint Theory", "the name is trimmed before it is stored")
        XCTAssertEqual(saved[0].directoryPath, folder("Mint-Theory"))
        XCTAssertEqual(saved[0].symbolName, "music.note")
        XCTAssertEqual(saved[0].tone, .purple)
        XCTAssertEqual(activity.events.first?.kind, .success)
    }

    @MainActor
    func testUpdateIsWrittenToDisk() throws {
        do {
            let container = try openContainer()
            let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: ActivityLog())
            let workspace = try store.create(from: WorkspaceDraft(folder: folder("Mint-Theory"), tone: .blue))

            var draft = WorkspaceDraft(editing: workspace)
            draft.name = "Theory"
            draft.tone = .orange
            draft.chooseFolder(folder("Lift"))
            try store.update(workspace, from: draft)
        }

        let saved = try reopenedWorkspaces()
        XCTAssertEqual(saved.map(\.name), ["Theory"])
        XCTAssertEqual(saved[0].tone, .orange)
        XCTAssertEqual(saved[0].directoryPath, folder("Lift"))
    }

    @MainActor
    func testEditingAWorkspaceDoesNotCollideWithItsOwnFolder() throws {
        let container = try openContainer()
        let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: ActivityLog())
        let workspace = try store.create(from: WorkspaceDraft(folder: folder("Lift"), tone: .blue))

        var draft = WorkspaceDraft(editing: workspace)
        draft.name = "Lift Gym"
        XCTAssertNoThrow(try store.update(workspace, from: draft))
    }

    @MainActor
    func testASecondWorkspaceOnTheSameFolderIsRefused() throws {
        let container = try openContainer()
        let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: ActivityLog())
        try store.create(from: WorkspaceDraft(folder: folder("Lift"), tone: .blue))

        XCTAssertThrowsError(try store.create(from: WorkspaceDraft(folder: folder("Lift") + "/", tone: .red))) { error in
            XCTAssertEqual(error as? WorkspaceStore.StoreError, .invalid([.folderInUse(by: "Lift")]))
        }
        XCTAssertEqual(try store.workspaces().count, 1)
    }

    @MainActor
    func testAnInvalidDraftIsNeverWritten() throws {
        let container = try openContainer()
        let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: ActivityLog())
        XCTAssertThrowsError(try store.create(from: WorkspaceDraft(folder: folder("Missing"), tone: .blue)))
        XCTAssertEqual(try store.workspaces().count, 0)
    }

    @MainActor
    func testDeleteRemovesTheWorkspaceAndItsServicesButNotTheFolder() throws {
        do {
            let container = try openContainer()
            let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: ActivityLog())
            let keep = try store.create(from: WorkspaceDraft(folder: folder("Lift"), tone: .blue))
            let doomed = try store.create(from: WorkspaceDraft(folder: folder("Mint-Theory"), tone: .teal))
            doomed.services = [WorkspaceService(name: "Vite", command: "npm run dev", expectedPort: 5173)]
            try container.mainContext.save()

            try store.delete(doomed)
            XCTAssertEqual(try store.workspaces().map(\.name), [keep.name])
        }

        let reopened = try openContainer().mainContext
        XCTAssertEqual(try reopened.fetch(FetchDescriptor<Workspace>()).map(\.name), ["Lift"])
        // Not trusted to the cascade rule: on macOS 14 it nullified the link and left the
        // service in the store with `workspace == nil`.
        XCTAssertEqual(try reopened.fetchCount(FetchDescriptor<WorkspaceService>()), 0, "services go with their workspace")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder("Mint-Theory")), "the project folder is never touched")
    }

    @MainActor
    func testNextToneSkipsColorsAlreadyInUse() throws {
        let container = try openContainer()
        let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: ActivityLog())
        try store.create(from: WorkspaceDraft(folder: folder("Lift"), tone: .blue))
        XCTAssertEqual(try store.nextTone(), .teal)
    }
}

/// Which running projects the Workspaces screen offers to add.
final class WorkspaceSuggestionTests: XCTestCase {
    private func service(port: Int, root: String?) -> DevService {
        DevService(
            port: port,
            networkProtocol: .tcp,
            addresses: ["127.0.0.1"],
            pid: Int32(port),
            fallbackProcessName: "node",
            process: nil,
            framework: nil,
            project: root.map { ProjectLocation(root: $0, workingDirectory: $0, marker: "package.json") }
        )
    }

    @MainActor
    func testOneSuggestionPerProjectSortedByName() {
        let services = [
            service(port: 5173, root: "/Users/me/Mint-Theory"),
            service(port: 5174, root: "/Users/me/Mint-Theory"),
            service(port: 3000, root: "/Users/me/Lift"),
            service(port: 5432, root: nil),
        ]

        let suggestions = WorkspaceStore.suggestions(from: services, existingFolders: [String]())
        XCTAssertEqual(suggestions.map(\.displayName), ["Lift", "Mint Theory"])
    }

    @MainActor
    func testAProjectAlreadyInAWorkspaceIsNotSuggested() {
        let services = [
            service(port: 5173, root: "/Users/me/Mint-Theory"),
            service(port: 3000, root: "/Users/me/Lift"),
        ]

        let suggestions = WorkspaceStore.suggestions(from: services, existingFolders: ["/Users/me/Lift/"])
        XCTAssertEqual(suggestions.map(\.root), ["/Users/me/Mint-Theory"])
    }
}
