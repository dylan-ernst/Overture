import AppKit
import XCTest
@testable import Overture

/// The window has no title bar band. The sidebar runs the full height with the window
/// controls over it, and every section draws its own header row (sidebar toggle, refresh,
/// title) below them.
///
/// None of this is visible on a machine without screen recording permission, so it is all
/// asserted against the real window: no band at the top, the sidebar reaching the window's
/// top edge, the header row clear of the window controls when they sit over the detail pane,
/// and the header's toggle actually driving the split view.
final class WindowChromeTests: XCTestCase {
    @MainActor
    func testThereIsNoTitleBarBand() async throws {
        let window = try await openMainWindow()
        XCTAssertTrue(window.styleMask.contains(.fullSizeContentView), "The content stops under a title bar instead of running to the top.")
        XCTAssertTrue(window.titlebarAccessoryViewControllers.isEmpty, "A titlebar accessory is still installed.")
        XCTAssertFalse(window.toolbar?.isVisible ?? false, "A toolbar is still showing and claims a band at the top.")

        let titlebar = window.frame.height - window.contentLayoutRect.height
        XCTAssertLessThanOrEqual(titlebar, 32, "The title bar is \(titlebar)pt tall, so the old 52pt band is back.")
    }

    @MainActor
    func testTheSidebarRunsTheFullHeightUnderTheWindowControls() async throws {
        let window = try await openMainWindow()
        let splitView = try XCTUnwrap(firstSplitView(in: try XCTUnwrap(window.contentView)))
        let sidebar = splitView.arrangedSubviews[0].convert(splitView.arrangedSubviews[0].bounds, to: nil)
        let contentTop = try XCTUnwrap(window.contentView).frame.height

        XCTAssertEqual(sidebar.maxY, contentTop, accuracy: 0.5, "The sidebar stops at y \(sidebar.maxY), short of the window's top at \(contentTop).")
        for frame in windowControlFrames(of: window) {
            XCTAssertLessThanOrEqual(frame.maxX, sidebar.maxX, "A window control at \(frame) is not over the sidebar.")
        }
    }

    /// Hidden, the sidebar leaves the window controls over the detail pane, so the header row
    /// has to start below them. The header is laid out at the window's safe area plus the
    /// header inset, so that is the line checked against the controls' lower edge.
    @MainActor
    func testTheHeaderRowClearsTheWindowControls() async throws {
        let window = try await openMainWindow()
        let height = window.frame.height
        let safeAreaTop = height - window.contentLayoutRect.maxY
        let headerTop = safeAreaTop + Theme.Size.sectionHeaderTopInset
        let controlsBottom = windowControlFrames(of: window).map { height - $0.minY }.max() ?? 0

        XCTAssertGreaterThan(controlsBottom, 0, "No window controls were found, so nothing was compared.")
        XCTAssertGreaterThanOrEqual(
            headerTop, controlsBottom + 4,
            "The header row starts at \(headerTop)pt but the window controls end at \(controlsBottom)pt, so they overlap with the sidebar hidden."
        )
    }

    /// The toggle lives in each section header now. Its keyboard shortcut is the one path a
    /// test can drive, and it runs the same action as a click.
    @MainActor
    func testTheHeaderToggleHidesAndShowsTheSidebar() async throws {
        let window = try await openMainWindow()
        let splitView = try XCTUnwrap(firstSplitView(in: try XCTUnwrap(window.contentView)))
        let sidebar = splitView.arrangedSubviews[0]
        let controlsBefore = windowControlFrames(of: window)

        func pressToggle() throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.control, .command],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1
            ))
            XCTAssertTrue(window.performKeyEquivalent(with: event), "Nothing answered Control-Command-S, so the header toggle is not in the window.")
        }

        try pressToggle()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertTrue(splitView.isSubviewCollapsed(sidebar), "The sidebar did not hide.")
        XCTAssertEqual(windowControlFrames(of: window), controlsBefore, "The window controls moved when the sidebar hid.")

        try pressToggle()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertFalse(splitView.isSubviewCollapsed(sidebar), "The sidebar did not come back.")
    }

    // MARK: Helpers

    @MainActor
    private func windowControlFrames(of window: NSWindow) -> [CGRect] {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { kind in
            window.standardWindowButton(kind).map { $0.convert($0.bounds, to: nil) }
        }
    }

    @MainActor
    private func openMainWindow() async throws -> NSWindow {
        NSApp.setActivationPolicy(.regular)
        try await Task.sleep(nanoseconds: 300_000_000)

        if let existing = NSApp.windows.first(where: { $0.identifier?.rawValue == MainWindowView.windowID }) {
            return existing
        }
        let menuItem = try XCTUnwrap(
            NSApp.mainMenu?.items.first(where: { $0.title == "Window" })?
                .submenu?.items.first(where: { $0.title == "Overture" }),
            "SwiftUI's window menu item is gone, so the real window cannot be opened."
        )
        NSApp.sendAction(try XCTUnwrap(menuItem.action), to: menuItem.target, from: menuItem)
        try await Task.sleep(nanoseconds: 1_800_000_000)
        return try XCTUnwrap(
            NSApp.windows.first(where: { $0.identifier?.rawValue == MainWindowView.windowID }),
            "The main window did not open."
        )
    }

    @MainActor
    private func firstSplitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        for subview in view.subviews {
            if let found = firstSplitView(in: subview) { return found }
        }
        return nil
    }
}
