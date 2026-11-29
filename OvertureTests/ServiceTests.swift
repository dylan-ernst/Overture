import SwiftData
import XCTest
@testable import Overture

/// An in-memory Keychain that can be told to fail, for the store's ordering rules.
final class MemorySecretStore: SecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UUID: [String: String]] = [:]
    /// A set of this key fails, as a locked or denied Keychain would.
    var failingKey: String?

    struct Failure: Error {}

    func value(for key: String, service: UUID) throws -> String? {
        lock.withLock { items[service]?[key] }
    }

    func setValue(_ value: String, for key: String, service: UUID) throws {
        try lock.withLock {
            if key == failingKey { throw Failure() }
            items[service, default: [:]][key] = value
        }
    }

    func removeValue(for key: String, service: UUID) throws {
        lock.withLock { _ = items[service]?.removeValue(forKey: key) }
    }

    func removeAll(service: UUID) throws {
        lock.withLock { _ = items.removeValue(forKey: service) }
    }

    func all(_ service: UUID) -> [String: String] {
        lock.withLock { items[service] ?? [:] }
    }
}

// MARK: - Draft rules

final class ServiceDraftTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("overture-service-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("web"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root.appendingPathComponent("README.md").path, contents: Data())
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func draft(name: String = "Frontend", command: String = "npm run dev") -> ServiceDraft {
        var draft = ServiceDraft()
        draft.name = name
        draft.command = command
        return draft
    }

    private func problems(_ draft: ServiceDraft, siblings: [ServiceDraft.Sibling] = []) -> [ServiceDraft.Problem] {
        draft.problems(workspaceDirectory: root.path, siblings: siblings)
    }

    func testAMinimalServiceIsValid() {
        XCTAssertEqual(problems(draft()), [])
    }

    func testNameAndCommandAreRequired() {
        XCTAssertEqual(problems(draft(name: " ", command: "  ")), [.missingName, .missingCommand])
    }

    func testNamesDoNotRepeatInsideAWorkspaceIgnoringCase() {
        XCTAssertEqual(problems(draft(name: "frontend"), siblings: [.init(name: "Frontend", port: nil)]), [.nameInUse])
    }

    func testACommandIsOneLine() {
        XCTAssertEqual(problems(draft(command: "npm install\nnpm run dev")), [.multilineCommand])
    }

    func testWorkingDirectoryResolvesAgainstTheWorkspace() {
        var draft = draft()
        XCTAssertEqual(draft.resolvedWorkingDirectory(in: root.path), root.path, "empty is the workspace folder")

        draft.workingDirectory = "web"
        XCTAssertEqual(draft.resolvedWorkingDirectory(in: root.path), root.appendingPathComponent("web").path)
        XCTAssertEqual(problems(draft), [])

        draft.workingDirectory = "missing"
        XCTAssertEqual(problems(draft), [.workingDirectoryNotFound])

        draft.workingDirectory = "README.md"
        XCTAssertEqual(problems(draft), [.workingDirectoryNotAFolder])

        draft.workingDirectory = "/tmp"
        XCTAssertEqual(draft.resolvedWorkingDirectory(in: root.path), "/tmp", "an absolute path is kept")
    }

    func testPortRules() {
        var draft = draft()
        draft.portText = "5173"
        XCTAssertEqual(draft.expectedPort, 5173)
        XCTAssertEqual(problems(draft), [])

        draft.portText = "abc"
        XCTAssertEqual(problems(draft), [.portNotANumber])
        draft.portText = "80"
        XCTAssertEqual(problems(draft), [.portNeedsRoot])
        draft.portText = "70000"
        XCTAssertEqual(problems(draft), [.portOutOfRange])
        XCTAssertNil(draft.expectedPort)

        draft.portText = "5432"
        XCTAssertEqual(problems(draft, siblings: [.init(name: "Database", port: 5432)]), [.portInUse(by: "Database")])

        draft.portText = ""
        XCTAssertNil(draft.expectedPort)
        XCTAssertEqual(problems(draft), [], "the port is optional")
    }

    func testEnvironmentRules() {
        var draft = draft()
        draft.environment = [
            EnvironmentEntry(key: " PORT ", value: "5173"),
            EnvironmentEntry(),
        ]
        XCTAssertEqual(problems(draft), [], "a blank row is dropped, not reported")
        XCTAssertEqual(draft.savedEnvironment.map(\.key), ["PORT"], "names are trimmed")

        draft.environment = [EnvironmentEntry(key: "", value: "x")]
        XCTAssertEqual(problems(draft), [.missingKey])

        draft.environment = [EnvironmentEntry(key: "1ST", value: "x"), EnvironmentEntry(key: "MY-VAR", value: "x")]
        XCTAssertEqual(problems(draft), [.invalidKey("1ST"), .invalidKey("MY-VAR")])

        draft.environment = [EnvironmentEntry(key: "A", value: "1"), EnvironmentEntry(key: "A", value: "2")]
        XCTAssertEqual(problems(draft), [.duplicateKey("A")])

        draft.environment = [EnvironmentEntry(key: "TOKEN", isSecret: true)]
        XCTAssertEqual(problems(draft), [.secretNeedsValue("TOKEN")])

        draft.environment = [EnvironmentEntry(key: "TOKEN", isSecret: true, keepsSavedSecret: true)]
        XCTAssertEqual(problems(draft), [], "a saved secret needs no value typed again")

        draft.environment = [EnvironmentEntry(key: "EMPTY", value: "")]
        XCTAssertEqual(problems(draft), [], "a plain variable may be empty")
    }

    func testEditingNeverLoadsASecretValue() {
        let service = WorkspaceService(name: "API", command: "uvicorn main:app", expectedPort: 8000)
        service.environmentValues = ["DEBUG": "1"]
        service.secretEnvironmentKeys = ["API_KEY"]

        let draft = ServiceDraft(editing: service)
        XCTAssertEqual(draft.portText, "8000")
        XCTAssertEqual(draft.environment.map(\.key), ["DEBUG", "API_KEY"])
        XCTAssertEqual(draft.environment[1].value, "")
        XCTAssertTrue(draft.environment[1].keepsSavedSecret)
    }
}

// MARK: - Suggestions from the project folder

final class ServiceSuggesterTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("overture-suggest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, _ text: String = "") throws {
        try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private var suggestion: ServiceSuggestion? {
        ServiceSuggester().suggestion(forFolder: folder.path)
    }

    func testAViteProject() throws {
        try write("package.json", #"{"scripts": {"dev": "vite", "build": "vite build"}}"#)
        XCTAssertEqual(suggestion, ServiceSuggestion(name: "Vite", command: "npm run dev", port: 5173, source: "package.json"))
    }

    func testTheLockfileDecidesThePackageManager() throws {
        try write("package.json", #"{"scripts": {"dev": "next dev"}}"#)
        try write("pnpm-lock.yaml")
        XCTAssertEqual(suggestion?.command, "pnpm dev")
        XCTAssertEqual(suggestion?.name, "Next.js")
        XCTAssertEqual(suggestion?.port, 3000)
    }

    func testAnExplicitPortWins() throws {
        try write("package.json", #"{"scripts": {"dev": "vite --port 4000"}}"#)
        XCTAssertEqual(suggestion?.port, 4000)
        XCTAssertEqual(ServiceSuggester.explicitPort(in: "astro dev --port=4321"), 4321)
        XCTAssertEqual(ServiceSuggester.explicitPort(in: "next dev -p 3001"), 3001)
    }

    func testStartIsTheFallbackScript() throws {
        try write("package.json", #"{"scripts": {"start": "node server.js"}}"#)
        XCTAssertEqual(suggestion, ServiceSuggestion(name: "Dev Server", command: "npm start", port: nil, source: "package.json"))
    }

    func testDjango() throws {
        try write("manage.py")
        XCTAssertEqual(suggestion?.command, "python3 manage.py runserver")
        XCTAssertEqual(suggestion?.port, 8000)
    }

    func testNothingToSuggest() throws {
        XCTAssertNil(suggestion, "an empty folder")
        try write("package.json", "not json")
        XCTAssertNil(suggestion, "a broken manifest is no suggestion, not a crash")
        try write("package.json", #"{"scripts": {"build": "tsc"}}"#)
        XCTAssertNil(suggestion, "no dev or start script")
    }

    func testTheRealProjectsOnThisMachine() throws {
        let lift = NSHomeDirectory() + "/Desktop/Developer/Personal/Lift"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: lift + "/package.json"), "Lift is not on this machine")
        let found = ServiceSuggester().suggestion(forFolder: lift)
        XCTAssertEqual(found?.command, "npm run dev")
        XCTAssertEqual(found?.port, 5173)
    }
}

// MARK: - The real Keychain

/// Against the login keychain, under a prefix no real item uses, removed afterwards.
final class KeychainSecretStoreTests: XCTestCase {
    private let store = KeychainSecretStore(servicePrefix: "dev.dylanernst.Overture.tests.\(UUID().uuidString)")
    private let service = UUID()

    override func tearDownWithError() throws {
        try store.removeAll(service: service)
    }

    func testSetReadReplaceAndRemove() throws {
        XCTAssertNil(try store.value(for: "API_KEY", service: service))

        try store.setValue("first", for: "API_KEY", service: service)
        XCTAssertEqual(try store.value(for: "API_KEY", service: service), "first")

        try store.setValue("second ✓", for: "API_KEY", service: service)
        XCTAssertEqual(try store.value(for: "API_KEY", service: service), "second ✓", "a set replaces, and text survives as UTF-8")

        try store.removeValue(for: "API_KEY", service: service)
        XCTAssertNil(try store.value(for: "API_KEY", service: service))
        XCTAssertNoThrow(try store.removeValue(for: "API_KEY", service: service), "removing nothing is not an error")
    }

    func testRemoveAllTakesOnlyThatService() throws {
        let other = UUID()
        defer { try? store.removeAll(service: other) }

        try store.setValue("a", for: "ONE", service: service)
        try store.setValue("b", for: "TWO", service: service)
        try store.setValue("c", for: "ONE", service: other)

        try store.removeAll(service: service)
        XCTAssertNil(try store.value(for: "ONE", service: service))
        XCTAssertNil(try store.value(for: "TWO", service: service))
        XCTAssertEqual(try store.value(for: "ONE", service: other), "c")
    }
}

// MARK: - Store: services

/// Every write proven by reopening the store file.
final class WorkspaceServiceStoreTests: XCTestCase {
    private var storeURL: URL!
    private var folder: URL!
    private let schema = Schema([Workspace.self, WorkspaceService.self])

    override func setUpWithError() throws {
        let temp = URL(fileURLWithPath: NSTemporaryDirectory())
        storeURL = temp.appendingPathComponent("overture-services-\(UUID().uuidString).store")
        folder = temp.appendingPathComponent("overture-app-\(UUID().uuidString)")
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
        try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
    }

    @MainActor
    private func makeStore(_ container: ModelContainer, secrets: SecretStoring) -> WorkspaceStore {
        WorkspaceStore(context: container.mainContext, secrets: secrets, activity: ActivityLog())
    }

    private func draft(_ name: String, command: String = "npm run dev", port: String = "", environment: [EnvironmentEntry] = []) -> ServiceDraft {
        var draft = ServiceDraft()
        draft.name = name
        draft.command = command
        draft.portText = port
        draft.environment = environment
        return draft
    }

    @MainActor
    private func reopenedServices() throws -> [WorkspaceService] {
        try openContainer().mainContext.fetch(FetchDescriptor<WorkspaceService>()).sorted { $0.startupOrder < $1.startupOrder }
    }

    /// Every byte SQLite holds for the store, including the write-ahead log.
    private func storeBytes() -> Data {
        ["", "-wal", "-shm"].reduce(into: Data()) { bytes, suffix in
            bytes.append(FileManager.default.contents(atPath: storeURL.path + suffix) ?? Data())
        }
    }

    @MainActor
    func testAServiceAndItsSecretRoundTripAndTheSecretNeverReachesTheDatabase() throws {
        let secrets = MemorySecretStore()
        let secretValue = "sk-live-\(UUID().uuidString)"
        var serviceID = UUID()

        do {
            let container = try openContainer()
            let store = makeStore(container, secrets: secrets)
            let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))
            let service = try store.addService(to: workspace, from: draft(
                "API",
                command: "uvicorn main:app --reload",
                port: "8000",
                environment: [
                    EnvironmentEntry(key: "DEBUG", value: "1"),
                    EnvironmentEntry(key: "API_KEY", value: secretValue, isSecret: true),
                ]
            ))
            serviceID = service.serviceID
        }

        let saved = try XCTUnwrap(try reopenedServices().first)
        XCTAssertEqual(saved.name, "API")
        XCTAssertEqual(saved.command, "uvicorn main:app --reload")
        XCTAssertEqual(saved.expectedPort, 8000)
        XCTAssertEqual(saved.serviceID, serviceID)
        XCTAssertEqual(saved.environmentValues, ["DEBUG": "1"])
        XCTAssertEqual(saved.secretEnvironmentKeys, ["API_KEY"])
        XCTAssertEqual(saved.workspace?.directoryPath, folder.path)

        XCTAssertEqual(secrets.all(serviceID), ["API_KEY": secretValue])
        XCTAssertNil(storeBytes().range(of: Data(secretValue.utf8)), "the secret value is nowhere in the database files")
        XCTAssertNotNil(storeBytes().range(of: Data("uvicorn main:app".utf8)), "the scan itself can find stored text")
    }

    @MainActor
    func testTheSameRoundTripThroughTheRealKeychain() throws {
        let keychain = KeychainSecretStore(servicePrefix: "dev.dylanernst.Overture.tests.\(UUID().uuidString)")
        var serviceID = UUID()
        defer { try? keychain.removeAll(service: serviceID) }

        do {
            let container = try openContainer()
            let store = makeStore(container, secrets: keychain)
            let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))
            serviceID = try store.addService(to: workspace, from: draft(
                "API", environment: [EnvironmentEntry(key: "TOKEN", value: "from-the-keychain", isSecret: true)]
            )).serviceID
        }

        let saved = try XCTUnwrap(try reopenedServices().first)
        let key = try XCTUnwrap(saved.secretEnvironmentKeys.first)
        XCTAssertEqual(try keychain.value(for: key, service: saved.serviceID), "from-the-keychain")
    }

    @MainActor
    func testServicesStartInTheOrderTheyWereAdded() throws {
        let container = try openContainer()
        let store = makeStore(container, secrets: MemorySecretStore())
        let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))
        try store.addService(to: workspace, from: draft("Database", command: "postgres"))
        try store.addService(to: workspace, from: draft("API", command: "uvicorn main:app"))
        try store.addService(to: workspace, from: draft("Web"))

        XCTAssertEqual(try reopenedServices().map(\.name), ["Database", "API", "Web"])
        XCTAssertEqual(try reopenedServices().map(\.startupOrder), [0, 1, 2])
    }

    @MainActor
    func testUpdatingReplacesKeepsAndDropsSecrets() throws {
        let secrets = MemorySecretStore()
        let container = try openContainer()
        let store = makeStore(container, secrets: secrets)
        let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))
        let service = try store.addService(to: workspace, from: draft("API", environment: [
            EnvironmentEntry(key: "KEEP", value: "kept", isSecret: true),
            EnvironmentEntry(key: "REPLACE", value: "old", isSecret: true),
            EnvironmentEntry(key: "DROP", value: "gone", isSecret: true),
            EnvironmentEntry(key: "PROMOTE", value: "now secret"),
        ]))

        var edit = ServiceDraft(editing: service)
        edit.environment.removeAll { $0.key == "DROP" }
        if let index = edit.environment.firstIndex(where: { $0.key == "REPLACE" }) {
            edit.environment[index].keepsSavedSecret = false
            edit.environment[index].value = "new"
        }
        if let index = edit.environment.firstIndex(where: { $0.key == "PROMOTE" }) {
            edit.environment[index].isSecret = true
        }
        try store.updateService(service, from: edit)

        XCTAssertEqual(secrets.all(service.serviceID), ["KEEP": "kept", "REPLACE": "new", "PROMOTE": "now secret"])
        let saved = try XCTUnwrap(try reopenedServices().first)
        XCTAssertEqual(Set(saved.secretEnvironmentKeys), ["KEEP", "REPLACE", "PROMOTE"])
        XCTAssertEqual(saved.environmentValues, [:], "a promoted variable leaves the database")
    }

    @MainActor
    func testAKeychainFailureSavesNothing() throws {
        let secrets = MemorySecretStore()
        let container = try openContainer()
        let store = makeStore(container, secrets: secrets)
        let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))

        secrets.failingKey = "SECOND"
        XCTAssertThrowsError(try store.addService(to: workspace, from: draft("API", environment: [
            EnvironmentEntry(key: "FIRST", value: "1", isSecret: true),
            EnvironmentEntry(key: "SECOND", value: "2", isSecret: true),
        ]))) { error in
            guard case .secretFailed = error as? WorkspaceStore.StoreError else {
                return XCTFail("expected a Keychain failure, got \(error)")
            }
        }

        XCTAssertEqual(try reopenedServices().count, 0, "no service was written")
        XCTAssertTrue(workspace.services.isEmpty)
    }

    @MainActor
    func testAFailedEditPutsTheOldSecretBack() throws {
        let secrets = MemorySecretStore()
        let container = try openContainer()
        let store = makeStore(container, secrets: secrets)
        let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))
        let service = try store.addService(to: workspace, from: draft("API", environment: [
            EnvironmentEntry(key: "A", value: "old-a", isSecret: true),
            EnvironmentEntry(key: "B", value: "old-b", isSecret: true),
        ]))

        var edit = ServiceDraft(editing: service)
        for index in edit.environment.indices {
            edit.environment[index].keepsSavedSecret = false
            edit.environment[index].value = "new"
        }
        secrets.failingKey = "B"
        XCTAssertThrowsError(try store.updateService(service, from: edit))
        XCTAssertEqual(secrets.all(service.serviceID), ["A": "old-a", "B": "old-b"], "A was written, then put back")
    }

    @MainActor
    func testRemovingAServiceTakesItsSecretsAndEveryDependencyOnIt() throws {
        let secrets = MemorySecretStore()
        let container = try openContainer()
        let store = makeStore(container, secrets: secrets)
        let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))
        let database = try store.addService(to: workspace, from: draft("Database", command: "postgres", environment: [
            EnvironmentEntry(key: "PGPASSWORD", value: "pw", isSecret: true),
        ]))
        let api = try store.addService(to: workspace, from: draft("API", command: "uvicorn main:app"))
        api.dependencyIDs = [database.serviceID]
        try container.mainContext.save()

        try store.deleteService(database)

        XCTAssertEqual(secrets.all(database.serviceID), [:])
        let saved = try reopenedServices()
        XCTAssertEqual(saved.map(\.name), ["API"])
        XCTAssertEqual(saved.first?.dependencyIDs, [])
    }

    @MainActor
    func testDeletingAWorkspaceTakesEveryServicesSecrets() throws {
        let secrets = MemorySecretStore()
        let container = try openContainer()
        let store = makeStore(container, secrets: secrets)
        let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))
        let api = try store.addService(to: workspace, from: draft("API", environment: [
            EnvironmentEntry(key: "TOKEN", value: "t", isSecret: true),
        ]))

        try store.delete(workspace)
        XCTAssertEqual(secrets.all(api.serviceID), [:])
        XCTAssertEqual(try reopenedServices().count, 0)
    }

    @MainActor
    func testTheStoreRefusesWhatTheEditorWould() throws {
        let container = try openContainer()
        let store = makeStore(container, secrets: MemorySecretStore())
        let workspace = try store.create(from: WorkspaceDraft(folder: folder.path, tone: .blue))
        try store.addService(to: workspace, from: draft("Web", port: "5173"))

        XCTAssertThrowsError(try store.addService(to: workspace, from: draft("Docs", port: "5173"))) { error in
            XCTAssertEqual(error as? WorkspaceStore.StoreError, .invalidService([.portInUse(by: "Web")]))
        }
    }
}
