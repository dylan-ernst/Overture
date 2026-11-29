import AppKit
import XCTest
@testable import Overture

/// The menu bar item is the app's front door, and nothing about it can be seen from a
/// machine without screen recording permission. So these drive the real status item the
/// test host installed and measure the popover it opens.
final class StatusItemTests: XCTestCase {
    @MainActor
    func testClickingTheIconOpensATransientPopoverAnchoredUnderIt() async throws {
        let button = try statusButton()
        let controller = try XCTUnwrap(button.target as? StatusItemController, "The status button is not wired to the controller.")
        let popover = controller.popover

        XCTAssertEqual(popover.behavior, .transient, "A click outside would not close it.")
        XCTAssertTrue(popover.animates, "The native open and close animation is off.")
        XCTAssertFalse(popover.isShown, "The popover was already open before any click.")

        button.performClick(nil)
        try await Task.sleep(nanoseconds: 600_000_000)

        XCTAssertTrue(popover.isShown, "Clicking the icon did not open the popover.")
        XCTAssertTrue(button.isHighlighted, "The icon should stay highlighted while its popover is open, like a menu.")

        let popoverWindow = try XCTUnwrap(popover.contentViewController?.view.window, "The popover has no window.")
        let buttonWindow = try XCTUnwrap(button.window)
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let frame = popoverWindow.frame

        // Hangs from the icon: its top edge, arrow included, meets the bottom of the menu
        // bar, and the icon sits inside its horizontal span so the arrow can point at it.
        XCTAssertEqual(frame.maxY, anchor.minY, accuracy: 6, "The popover top is at \(frame.maxY), the icon's bottom at \(anchor.minY).")
        XCTAssertTrue(
            (frame.minX...frame.maxX).contains(anchor.midX),
            "The icon's centre \(anchor.midX) is outside the popover's span \(frame.minX)...\(frame.maxX)."
        )
        XCTAssertGreaterThan(frame.width, Theme.Size.menuBarWidth - 1, "The content was not sized into the popover.")

        button.performClick(nil)
        try await Task.sleep(nanoseconds: 600_000_000)

        XCTAssertFalse(popover.isShown, "A second click on the icon did not close the popover.")
        XCTAssertFalse(button.isHighlighted, "The icon stayed highlighted after its popover closed.")
    }

    @MainActor
    private func statusButton() throws -> NSStatusBarButton {
        let windowKinds = NSApp.windows.map { String(describing: type(of: $0)) }
        let found = NSApp.windows.compactMap(\.contentView).lazy.compactMap(findStatusButton).first
        return try XCTUnwrap(found, "Overture's status item was never installed. Windows: \(windowKinds)")
    }

    @MainActor
    private func findStatusButton(in view: NSView) -> NSStatusBarButton? {
        if let button = view as? NSStatusBarButton, button.target is StatusItemController { return button }
        return view.subviews.lazy.compactMap(findStatusButton).first
    }
}
