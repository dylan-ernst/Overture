import SwiftData
import XCTest
@testable import Overture

/// Workspaces are the feature phase 2 is built on, so the schema is proven to round trip
/// through a real store on disk, not only through memory.
final class WorkspacePersistenceTests: XCTestCase {
    private var storeURL: URL!

    override func setUpWithError() throws {
        storeURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("overture-tests-\(UUID().uuidString).store")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: storeURL)
    }

    @MainActor
    func testWorkspaceSurvivesClosingAndReopeningTheStore() throws {
        let schema = Schema([Workspace.self, WorkspaceService.self])
        let configuration = ModelConfiguration(url: storeURL)
        var databaseID = UUID()

        do {
            let container = try ModelContainer(for: schema, configurations: configuration)
            let workspace = Workspace(name: "My Web Application", directoryPath: "/Users/dylan/app", tone: .purple)
            let database = WorkspaceService(name: "Database", command: "docker compose up postgres", expectedPort: 5432, startupOrder: 2)
            databaseID = database.serviceID
            workspace.services = [
                WorkspaceService(name: "Frontend", command: "npm run dev", expectedPort: 5173, startupOrder: 0),
                WorkspaceService(name: "Backend", command: "uvicorn main:app --reload", expectedPort: 8000, startupOrder: 1, dependencyIDs: [database.serviceID]),
                database,
            ]
            container.mainContext.insert(workspace)
            try container.mainContext.save()
        }

        // A second container opening the same file is the only honest proof it was written.
        let reopened = try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeURL))
        let saved = try reopened.mainContext.fetch(FetchDescriptor<Workspace>())

        XCTAssertEqual(saved.count, 1)
        let workspace = try XCTUnwrap(saved.first)
        XCTAssertEqual(workspace.name, "My Web Application")
        XCTAssertEqual(workspace.tone, .purple)
        XCTAssertEqual(workspace.orderedServices.map(\.name), ["Frontend", "Backend", "Database"])
        XCTAssertEqual(workspace.orderedServices[1].dependencyIDs, [databaseID])
        XCTAssertEqual(workspace.orderedServices[2].serviceID, databaseID)
        XCTAssertEqual(workspace.orderedServices[0].expectedPort, 5173)
    }
}
