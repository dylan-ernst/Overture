import AppKit
import SwiftUI
import XCTest
@testable import Overture

/// The sidebar is a `NavigationSplitView` column, so AppKit owns the slide. These pin the
/// width numbers against each other, because they live in three different places and
/// nothing else would catch them drifting.
///
/// Correction, measured 2026-11-27: the earlier claim here was that a window too small to
/// hold both minimums is what makes the slide finish in two parts. It is not.
/// `detailMinimumWidth` is a SwiftUI `.frame(minWidth:)` and never reaches AppKit at all,
/// measured on the backing split view item as `minimumThickness = -1`, so it cannot make
/// AppKit resize anything. What it does do is keep the detail pane's own content from
/// being laid out narrower than this, and the window minimum below is what actually keeps
/// the panes apart. The two-part slide has a different cause entirely, recorded in the
/// effort note.
final class WindowLayoutTests: XCTestCase {
    func testWindowMinimumHoldsBothPanesWithTheSidebarOpen() {
        let needed = Theme.Size.sidebarWidth + Theme.Size.detailMinimumWidth

        XCTAssertGreaterThanOrEqual(
            Theme.Size.minimumWindowWidth,
            needed,
            "At the smallest window the open sidebar would squeeze the detail pane below its minimum, so the slide has to resize the window to finish."
        )
    }

    func testWindowMinimumHoldsBothPanesWithTheSidebarDraggedWide() {
        let needed = Theme.Size.sidebarMaximumWidth + Theme.Size.detailMinimumWidth

        XCTAssertGreaterThanOrEqual(
            Theme.Size.minimumWindowWidth,
            needed,
            "Dragging the divider to its maximum would push the detail pane under its minimum at the smallest window."
        )
    }

    func testWindowMinimumHoldsTheDetailPaneWithTheSidebarClosed() {
        XCTAssertGreaterThanOrEqual(
            Theme.Size.minimumWindowWidth,
            Theme.Size.detailMinimumWidth,
            "The detail pane cannot fit on its own at the smallest window."
        )
    }

    /// The bar sits above the detail pane and has to lift off it. Nothing else would
    /// catch the two colours being swapped or drifting together, and on a machine with no
    /// screen recording permission nobody would see it.
    func testTheTopBarIsLighterThanThePaneBelowIt() {
        for scheme in [ColorScheme.dark, .light] {
            let bar = NSColor(Theme.Surface.bar(scheme)).usingColorSpace(.deviceRGB)
            let pane = NSColor(Theme.Surface.top(scheme)).usingColorSpace(.deviceRGB)
            let barLuma = bar?.brightnessComponent ?? 0
            let paneLuma = pane?.brightnessComponent ?? 0
            XCTAssertGreaterThan(
                barLuma, paneLuma,
                "In \(scheme) the top bar (\(barLuma)) is not lighter than the pane under it (\(paneLuma))."
            )
        }
    }

    func testTheSidebarWidthRangeIsOrdered() {
        XCTAssertLessThanOrEqual(Theme.Size.sidebarMinimumWidth, Theme.Size.sidebarWidth)
        XCTAssertLessThanOrEqual(Theme.Size.sidebarWidth, Theme.Size.sidebarMaximumWidth)
    }
}
