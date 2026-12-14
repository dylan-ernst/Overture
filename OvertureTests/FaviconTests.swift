import AppKit
import SwiftData
import XCTest
@testable import Overture

/// Where a project's favicon is found, which one wins, and that the choice between it and a
/// symbol survives a save.
final class FaviconLocatorTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("overture-favicon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Writes a real, decodable PNG, so the test proves what the app will actually draw.
    @discardableResult
    static func writePNG(_ relativePath: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    private func write(_ relativePath: String, contents: String) throws {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
    }

    func testAFaviconInPublicIsFound() throws {
        let png = try Self.writePNG("public/favicon.png", in: root)
        XCTAssertEqual(FaviconLocator.favicon(in: root.path)?.path, png.path)
    }

    func testAFaviconAtTheFolderRootIsFound() throws {
        let png = try Self.writePNG("favicon.png", in: root)
        XCTAssertEqual(FaviconLocator.favicon(in: root.path)?.path, png.path)
    }

    func testTheSharperFileWinsOverTheLikelierFolder() throws {
        try Self.writePNG("public/favicon.png", in: root)
        let touch = try Self.writePNG("assets/apple-touch-icon.png", in: root)
        XCTAssertEqual(FaviconLocator.favicon(in: root.path)?.path, touch.path)
    }

    func testAVectorWinsOverAPNG() throws {
        try Self.writePNG("public/favicon.png", in: root)
        try write("public/favicon.svg", contents: #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 8"><rect width="8" height="8" fill="red"/></svg>"#)
        XCTAssertEqual(FaviconLocator.favicon(in: root.path)?.lastPathComponent, "favicon.svg")
    }

    func testAFileThatDoesNotDecodeIsSkippedForTheNextOne() throws {
        try write("public/apple-touch-icon.png", contents: "not an image")
        try write("public/icon.png", contents: "")
        let png = try Self.writePNG("public/favicon.png", in: root)
        XCTAssertEqual(FaviconLocator.favicon(in: root.path)?.path, png.path)
    }

    func testAFolderNamedLikeAFaviconIsNotOne() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("public/favicon.png"), withIntermediateDirectories: true)
        XCTAssertNil(FaviconLocator.favicon(in: root.path))
    }

    func testIconsInsideDependenciesAreNeverPickedUp() throws {
        try Self.writePNG("node_modules/some-package/favicon.png", in: root)
        try Self.writePNG("public/deep/nested/favicon.png", in: root)
        XCTAssertNil(FaviconLocator.favicon(in: root.path), "Only the fixed list of folders is checked.")
    }

    func testNoFolderMeansNoFavicon() {
        XCTAssertNil(FaviconLocator.favicon(in: ""))
        XCTAssertNil(FaviconLocator.favicon(in: root.appendingPathComponent("missing").path))
    }

    @MainActor
    func testTheCacheSeesANewFaviconOnceItLooksAgain() async throws {
        let cache = FaviconCache()
        let first = await cache.lookUp(root.path)
        XCTAssertNil(first)

        let png = try Self.writePNG("public/favicon.png", in: root)
        XCTAssertNil(cache.favicon(in: root.path, now: Date()), "Still the remembered answer until it looks again.")
        let found = await cache.lookUp(root.path)
        XCTAssertEqual(found?.path, png.path)
        XCTAssertEqual(cache.favicon(in: root.path)?.path, png.path)

        cache.forget(root.path)
        try FileManager.default.removeItem(at: png)
        let gone = await cache.lookUp(root.path)
        XCTAssertNil(gone)
    }

    /// The first read answers from memory at once and starts the lookup; the answer is there
    /// a moment later without anyone asking again. This is what keeps a folder behind a
    /// privacy prompt from freezing the window.
    @MainActor
    func testAReadNeverWaitsOnTheDiskAndFillsInLater() async throws {
        let png = try Self.writePNG("public/favicon.png", in: root)
        let cache = FaviconCache()

        XCTAssertNil(cache.favicon(in: root.path), "Nothing is known yet, and the read does not wait to find out.")
        for _ in 0..<50 where cache.favicon(in: root.path) == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(cache.favicon(in: root.path)?.path, png.path)

        XCTAssertNil(cache.image(at: png))
        for _ in 0..<50 where cache.image(at: png) == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(cache.image(at: png)?.size, NSSize(width: 4, height: 4))
    }

    @MainActor
    func testTheCacheDecodesTheImage() async throws {
        let png = try Self.writePNG("public/favicon.png", in: root)
        let loaded = await FaviconCache().loadImage(at: png)
        let image = try XCTUnwrap(loaded)
        XCTAssertTrue(image.isValid)
        XCTAssertEqual(image.size, NSSize(width: 4, height: 4))
    }

    @MainActor
    func testADeletedFaviconIsDropped() async throws {
        let cache = FaviconCache()
        let png = try Self.writePNG("public/favicon.png", in: root)
        _ = await cache.loadImage(at: png)

        try FileManager.default.removeItem(at: png)
        let missing = await cache.loadImage(at: png)
        XCTAssertNil(missing, "A favicon that was deleted is dropped, not kept from memory.")
    }
}

final class WorkspaceFaviconChoiceTests: XCTestCase {
    private var storeURL: URL!
    private var project: URL!

    override func setUpWithError() throws {
        let temp = URL(fileURLWithPath: NSTemporaryDirectory())
        storeURL = temp.appendingPathComponent("overture-favicon-store-\(UUID().uuidString).store")
        project = temp.appendingPathComponent("overture-favicon-project-\(UUID().uuidString)")
        try FaviconLocatorTests.writePNG("public/favicon.png", in: project)
    }

    override func tearDownWithError() throws {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
        }
        try? FileManager.default.removeItem(at: project)
    }

    @MainActor
    private func openContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([Workspace.self, WorkspaceService.self]),
            configurations: ModelConfiguration(url: storeURL)
        )
    }

    func testPickingASymbolPrefersItAndPickingTheFaviconUndoesThat() {
        var draft = WorkspaceDraft(folder: project.path, tone: .blue)
        XCTAssertFalse(draft.prefersSymbol, "A new workspace shows its favicon by default.")

        draft.chooseSymbol("leaf.fill")
        XCTAssertTrue(draft.prefersSymbol)
        XCTAssertEqual(draft.symbolName, "leaf.fill")

        draft.chooseFavicon()
        XCTAssertFalse(draft.prefersSymbol)
        XCTAssertEqual(draft.symbolName, "leaf.fill", "The symbol is kept as the fallback.")
    }

    @MainActor
    func testAWorkspaceShowsItsFaviconUnlessASymbolWasPicked() async {
        let workspace = Workspace(name: "Site", directoryPath: project.path)
        await FaviconCache.shared.lookUp(project.path)
        XCTAssertEqual(workspace.shownFaviconURL?.lastPathComponent, "favicon.png")

        workspace.prefersSymbol = true
        XCTAssertNil(workspace.shownFaviconURL)
    }

    @MainActor
    func testTheChoiceSurvivesASaveAndReopen() throws {
        do {
            let container = try openContainer()
            let store = WorkspaceStore(context: container.mainContext, secrets: MemorySecretStore(), activity: ActivityLog())
            let workspace = try store.create(from: WorkspaceDraft(folder: project.path, tone: .blue))

            var draft = WorkspaceDraft(editing: workspace)
            XCTAssertFalse(draft.prefersSymbol)
            draft.chooseSymbol("bolt.fill")
            try store.update(workspace, from: draft)
        }

        let saved = try openContainer().mainContext.fetch(FetchDescriptor<Workspace>())
        XCTAssertEqual(saved.count, 1)
        XCTAssertTrue(saved[0].prefersSymbol)
        XCTAssertEqual(saved[0].symbolName, "bolt.fill")
        XCTAssertEqual(WorkspaceDraft(editing: saved[0]).prefersSymbol, true, "Editing again starts on the saved choice.")
    }

    func testTheWorkspaceCardCarriesTheFaviconIntoThePopover() {
        let favicon = project.appendingPathComponent("public/favicon.png")
        let summary = WorkspaceSummary(
            id: project.path, name: "Site", directory: project.path,
            symbolName: "folder", faviconURL: favicon, tone: .blue, services: []
        )
        let groups = ServiceGrouping.groups(workspaces: [summary], live: [])
        XCTAssertEqual(groups.first?.faviconURL, favicon)
        XCTAssertEqual(groups.first?.with(rows: []).faviconURL, favicon, "Filtering keeps the favicon.")
    }
}
