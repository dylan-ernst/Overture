import AppKit
import SwiftUI

/// Lays the window's content out below the title bar instead of underneath it, so the bar
/// is one band across the whole window, window controls included, with the sidebar and the
/// detail pane both starting beneath it.
///
/// SwiftUI gives a window with a unified toolbar `.fullSizeContentView`, which extends the
/// content view up under the title bar. The bar's material blends whatever lies beneath it,
/// so the sidebar's own `NSVisualEffectView` showed through above the sidebar and the bar
/// read as two colours: measured `525251` over the sidebar against `474747` over the
/// detail. Without the flag the content view ends at the bar's lower edge, the bar sits over
/// the window's own colour alone, and it measures one colour edge to edge. The sidebar's
/// material is untouched below the bar and the divider keeps its native 1pt line.
///
/// `allowsFullHeightLayout = false` on the sidebar's split view item was tried first. It
/// merges the title bar into one section but leaves the sidebar material running up under
/// it, and after any relayout it opens a 3pt gap between the columns.
struct ContentBelowTitlebar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.isHidden = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // The window is not attached on the first layout pass, so this has to wait a turn.
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            Self.apply(to: window)
        }
    }

    @MainActor
    static func apply(to window: NSWindow) {
        guard window.styleMask.contains(.fullSizeContentView) else { return }

        // Removing the flag keeps the content size and grows the frame by the bar's height,
        // measured at 52pt. Restoring the frame keeps the window where and how big the
        // person left it, and stops the saved frame creeping taller on every launch.
        let frame = window.frame
        window.styleMask.remove(.fullSizeContentView)
        window.setFrame(frame, display: true)
    }
}
