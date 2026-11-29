import AppKit
import XCTest
@testable import Overture

/// The top bar is one band across the whole window, with the sidebar and the detail pane
/// both beneath it. A unified `NSToolbar` grows the titlebar from 28pt to 52pt and makes
/// AppKit centre the window controls in it. A titlebar accessory holds the sidebar toggle
/// and refresh on that same line, fixed beside the window controls, and the page title is
/// the toolbar's one item, laid out after them. Moving the window controls by hand instead
/// does not survive a resize, measured: they snap back to 14pt.
///
/// None of this is visible on a machine without screen recording permission, so it is all
/// asserted against the rendered window: the controls on the window buttons' centre line,
/// the controls and the title holding still when the sidebar moves, and the bar staying one
/// band with nothing running up under it.
final class WindowChromeTests: XCTestCase {
    @MainActor
    func testTheBarsButtonsShareTheWindowControlsCentreLine() async throws {
        let window = try await openMainWindow()
        XCTAssertNotNil(window.toolbar, "No toolbar, so the tall band and its centred window controls are gone.")
        XCTAssertEqual(window.toolbar?.items.count, 1, "The toolbar should hold the page title and nothing else; the buttons belong to the titlebar accessory.")
        XCTAssertEqual(window.toolbarStyle, .unified, "Only the unified style gives the 52pt band the controls are centred in.")

        let controlCentres = windowControlCentreLines(of: window)
        XCTAssertEqual(controlCentres.count, 3, "Expected close, minimise and zoom.")
        let controlLine = try XCTUnwrap(controlCentres.first)
        for centre in controlCentres {
            XCTAssertEqual(centre, controlLine, accuracy: 0.5, "The window controls are not on one line as it is.")
        }

        XCTAssertFalse(window.titlebarAccessoryViewControllers.isEmpty, "The titlebar accessory never installed.")
        let buttons = titlebarButtonFrames(in: window)
        XCTAssertGreaterThanOrEqual(buttons.count, 2, "Expected the sidebar toggle and refresh, found \(buttons.count).")

        let height = window.frame.height
        for frame in buttons {
            XCTAssertEqual(
                height - frame.midY, controlLine, accuracy: 1.5,
                "A titlebar control's centre is at \(height - frame.midY) but the window controls sit at \(controlLine), so the bar is not even on the Y axis."
            )
        }
    }

    @MainActor
    func testTheBarsButtonsDoNotMoveWhenTheSidebarToggles() async throws {
        let window = try await openMainWindow()
        let splitView = try XCTUnwrap(firstSplitView(in: try XCTUnwrap(window.contentView)))

        let whenOpen = titlebarButtonFrames(in: window)
        XCTAssertGreaterThanOrEqual(whenOpen.count, 2)

        let openDetailWidth = splitView.arrangedSubviews[1].frame.width
        let toggle = try XCTUnwrap(titlebarButtons(in: window).first, "The toggle was not reachable.")
        toggle.performClick(nil)
        try await Task.sleep(nanoseconds: 1_000_000_000)

        XCTAssertGreaterThan(
            splitView.arrangedSubviews[1].frame.width, openDetailWidth,
            "The sidebar never closed, so the comparison below proves nothing."
        )

        let whenClosed = titlebarButtonFrames(in: window)
        XCTAssertEqual(whenClosed.count, whenOpen.count, "The bar gained or lost a button when the sidebar closed.")
        for (open, closed) in zip(whenOpen, whenClosed) {
            XCTAssertEqual(
                open, closed,
                "A titlebar control moved from \(open) to \(closed) when the sidebar closed. It is a titlebar accessory so that it cannot."
            )
        }

        toggle.performClick(nil)
        try await Task.sleep(nanoseconds: 1_000_000_000)
    }

    /// The bar is one band across the whole window with both columns beneath it. The bar's
    /// material blends whatever lies under it, so if the content view runs up under the bar
    /// the sidebar's material shows through above the sidebar and the bar reads as two
    /// colours, measured `525251` against `474747`. Checked on the real window's geometry:
    /// the content view ends at the bar, one bar material spans the full width, and both
    /// columns start below it, in every sidebar state.
    @MainActor
    func testTheBarIsOneBandAboveBothColumns() async throws {
        let window = try await openMainWindow()
        let contentView = try XCTUnwrap(window.contentView)
        let splitView = try XCTUnwrap(firstSplitView(in: contentView))
        let controller = try XCTUnwrap(splitView.delegate as? NSSplitViewController, "The split view controller was not reachable, so nothing below would be driven.")
        let sidebar = splitView.arrangedSubviews[0]
        let originalWidth = sidebar.frame.width
        defer { splitView.setPosition(originalWidth, ofDividerAt: 0) }

        XCTAssertFalse(window.styleMask.contains(.fullSizeContentView), "The content view still runs up under the title bar.")

        func assertLayout(_ state: String) throws {
            let barBottom = contentView.convert(contentView.bounds, to: nil).maxY
            let bars = titlebarMaterials(in: window)
            XCTAssertEqual(bars.count, 1, "\(state): the title bar is in \(bars.count) sections, not one band.")
            let bar = try XCTUnwrap(bars.first)
            XCTAssertEqual(bar.minX, 0, accuracy: 0.5, "\(state): the bar starts at x \(bar.minX), not the window's leading edge.")
            XCTAssertEqual(bar.width, window.frame.width, accuracy: 0.5, "\(state): the bar is \(bar.width)pt wide in a \(window.frame.width)pt window.")
            XCTAssertEqual(bar.minY, barBottom, accuracy: 0.5, "\(state): the bar's lower edge is at y \(bar.minY) but the content ends at y \(barBottom).")
            for column in splitView.arrangedSubviews {
                let top = column.convert(column.bounds, to: nil).maxY
                XCTAssertLessThanOrEqual(top, bar.minY + 0.5, "\(state): a column reaches y \(top), up under the bar that starts at y \(bar.minY).")
            }
        }

        try assertLayout("open")
        splitView.setPosition(Theme.Size.sidebarMaximumWidth - 10, ofDividerAt: 0)
        try await Task.sleep(nanoseconds: 600_000_000)
        try assertLayout("dragged")

        controller.toggleSidebar(nil)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertTrue(splitView.isSubviewCollapsed(sidebar), "The sidebar never collapsed, so this state proves nothing.")
        try assertLayout("collapsed")

        controller.toggleSidebar(nil)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try assertLayout("reopened")
    }

    /// The title is the toolbar's one item and AppKit lays it out after the accessory, so it
    /// must clear the toggle and refresh and hold one position whatever the sidebar does.
    @MainActor
    func testThePageTitleClearsTheButtonsAndHoldsStill() async throws {
        let window = try await openMainWindow()
        let splitView = try XCTUnwrap(firstSplitView(in: try XCTUnwrap(window.contentView)))
        let controller = try XCTUnwrap(splitView.delegate as? NSSplitViewController)
        let sidebar = splitView.arrangedSubviews[0]
        let titleView = try XCTUnwrap(window.toolbar?.items.first?.view, "The page title is not in the toolbar.")
        let accessory = try XCTUnwrap(window.titlebarAccessoryViewControllers.first?.view)
        let accessoryMaxX = accessory.convert(accessory.bounds, to: nil).maxX
        let originalWidth = sidebar.frame.width
        defer { splitView.setPosition(originalWidth, ofDividerAt: 0) }

        func titleMinX() -> CGFloat { titleView.convert(titleView.bounds, to: nil).minX }
        let openX = titleMinX()
        XCTAssertGreaterThanOrEqual(openX, accessoryMaxX, "The title starts at x \(openX), under the toggle and refresh that end at x \(accessoryMaxX).")

        splitView.setPosition(Theme.Size.sidebarMaximumWidth - 10, ofDividerAt: 0)
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(titleMinX(), openX, accuracy: 0.5, "The title moved when the divider was dragged.")

        controller.toggleSidebar(nil)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertTrue(splitView.isSubviewCollapsed(sidebar), "The sidebar never collapsed, so the check below proves nothing.")
        XCTAssertEqual(titleMinX(), openX, accuracy: 0.5, "The title moved when the sidebar collapsed.")

        controller.toggleSidebar(nil)
        try await Task.sleep(nanoseconds: 1_000_000_000)
    }

    /// A badge competes with the title for the row's width, and the longer names wrapped
    /// onto a second line rather than the row growing. A wrapped row is a taller row.
    @MainActor
    func testSidebarRowsStayOnOneLine() async throws {
        let window = try await openMainWindow()
        let splitView = try XCTUnwrap(firstSplitView(in: try XCTUnwrap(window.contentView)))

        var tables: [NSTableView] = []
        collectTables(splitView.arrangedSubviews[0], into: &tables)
        let table = try XCTUnwrap(tables.first, "No sidebar table, so no row was measured.")
        XCTAssertGreaterThan(table.numberOfRows, 1, "The sidebar is empty.")

        // Section headers are shorter and the spacer row is zero; the item rows are the
        // ones that must all match.
        let itemHeights = (0 ..< table.numberOfRows)
            .map { table.rect(ofRow: $0).height }
            .filter { $0 > 20 }
        XCTAssertFalse(itemHeights.isEmpty, "No item rows were measured.")
        XCTAssertEqual(
            Set(itemHeights.map { Int($0.rounded()) }).count, 1,
            "Sidebar rows are not all the same height (\(itemHeights)), so a title is wrapping onto a second line."
        )
    }

    // MARK: Helpers

    /// The title bar's own material views, one per section of the bar.
    @MainActor
    private func titlebarMaterials(in window: NSWindow) -> [CGRect] {
        guard let frameView = window.contentView?.superview else { return [] }
        var found: [NSVisualEffectView] = []
        collectMaterials(frameView, into: &found)
        return found
            .filter { $0.material == .titlebar && !$0.isHidden }
            .map { $0.convert($0.bounds, to: nil) }
    }

    @MainActor
    private func collectMaterials(_ view: NSView, into out: inout [NSVisualEffectView]) {
        if let material = view as? NSVisualEffectView { out.append(material) }
        for subview in view.subviews { collectMaterials(subview, into: &out) }
    }

    @MainActor
    private func collectTables(_ view: NSView, into out: inout [NSTableView]) {
        if let table = view as? NSTableView { out.append(table) }
        for subview in view.subviews { collectTables(subview, into: &out) }
    }


    @MainActor
    private func windowControlCentreLines(of window: NSWindow) -> [CGFloat] {
        let height = window.frame.height
        return [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { kind in
            guard let button = window.standardWindowButton(kind) else { return nil }
            return height - button.convert(button.bounds, to: nil).midY
        }
    }

    @MainActor
    private func titlebarButtons(in window: NSWindow) -> [NSButton] {
        var found: [NSButton] = []
        for accessory in window.titlebarAccessoryViewControllers {
            collectButtons(accessory.view, into: &found)
        }
        return found.sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    @MainActor
    private func titlebarButtonFrames(in window: NSWindow) -> [CGRect] {
        titlebarButtons(in: window).map { $0.convert($0.bounds, to: nil) }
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
    private func collectButtons(_ view: NSView, into out: inout [NSButton]) {
        if let button = view as? NSButton, !button.isHidden { out.append(button) }
        for subview in view.subviews { collectButtons(subview, into: &out) }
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
