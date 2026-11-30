import AppKit
import XCTest
@testable import Overture

/// Folding a project card resizes the popover's window on every frame. Nothing about it
/// can be seen from a machine without screen recording, so this folds a real card in the
/// real popover and samples the window while it moves.
final class PopoverFoldTests: XCTestCase {
    @MainActor
    func testFoldingACardMovesTheWindowSmoothlyBothWays() async throws {
        let button = try XCTUnwrap(NSApp.windows.compactMap(\.contentView).lazy.compactMap(Self.statusButton).first)
        let controller = try XCTUnwrap(button.target as? StatusItemController)
        button.performClick(nil)
        defer { controller.popover.performClose(nil) }
        try await Task.sleep(nanoseconds: 800_000_000)

        let host = try XCTUnwrap(controller.popover.contentViewController?.view)
        var headers: [NSObject] = []
        Self.collectCardHeaders(in: host, into: &headers)
        guard let header = headers.last else {
            throw XCTSkip("No project card is in the popover on this machine, so there is nothing to fold.")
        }
        XCTAssertTrue(controller.popover.animates, "The popover's open and close animation was left off.")

        let openHeight = host.frame.height
        for direction in ["collapse", "expand"] {
            let heights = try await sampleFold(of: header, host: host)
            let steps = zip(heights, heights.dropFirst()).map { $1 - $0 }.filter { $0 != 0 }
            let label = "\(direction): \(heights.map { Int($0) })"

            XCTAssertGreaterThanOrEqual(steps.count, 8, "The window moved in too few steps to read as one motion. \(label)")
            XCTAssertTrue(
                steps.allSatisfy { $0 > 0 } || steps.allSatisfy { $0 < 0 },
                "The window reversed direction partway through, a second animator. \(label)"
            )
            XCTAssertLessThan(
                steps.map(abs).max() ?? 0, 20,
                "The window jumped in one frame instead of following the cards. \(label)"
            )
            XCTAssertEqual(
                Set(heights.suffix(10)).count, 1,
                "The window was still moving after the fold should have finished. \(label)"
            )
        }
        XCTAssertEqual(host.frame.height, openHeight, accuracy: 1, "Folding and unfolding did not bring the window back to its height.")
        XCTAssertTrue(controller.popover.animates, "A fold left the popover's open and close animation off.")
    }

    /// Presses the card header and records the content view's height every few ms.
    @MainActor
    private func sampleFold(of header: NSObject, host: NSView) async throws -> [CGFloat] {
        var heights: [CGFloat] = []
        let start = CACurrentMediaTime()
        _ = header.perform(NSSelectorFromString("accessibilityPerformPress"))
        while CACurrentMediaTime() - start < 0.45 {
            heights.append(host.frame.height)
            try await Task.sleep(nanoseconds: 4_000_000)
        }
        return heights
    }

    /// A card's header is the one element whose accessibility value says it folds.
    @MainActor
    private static func collectCardHeaders(in element: NSObject, into found: inout [NSObject]) {
        let value = element.responds(to: NSSelectorFromString("accessibilityValue"))
            ? element.value(forKey: "accessibilityValue") as? String : nil
        if value == "Expanded" || value == "Collapsed" { found.append(element) }
        let children = element.responds(to: NSSelectorFromString("accessibilityChildren"))
            ? element.value(forKey: "accessibilityChildren") as? [NSObject] : nil
        for child in children ?? [] { collectCardHeaders(in: child, into: &found) }
    }

    @MainActor
    private static func statusButton(in view: NSView) -> NSStatusBarButton? {
        if let button = view as? NSStatusBarButton, button.target is StatusItemController { return button }
        return view.subviews.lazy.compactMap(statusButton).first
    }
}
