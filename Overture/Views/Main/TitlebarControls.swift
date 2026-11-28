import AppKit
import SwiftUI

/// Puts the sidebar toggle and refresh in the window's titlebar, pinned to its leading
/// edge beside the window controls, and makes that titlebar tall enough to hold them.
///
/// The empty toolbar is what grows the band: AppKit takes the titlebar from 28pt to 52pt
/// and centres the window controls in it, measured at 26pt below the window's top. Nothing
/// is ever added to that toolbar. Items in it would belong to `NavigationSplitView`, which
/// splits a toolbar into one region per column, so they would start at the detail column's
/// leading edge and slide with the divider: measured at x 209 with the sidebar open
/// against x 91 with it closed, even when declared on the whole window. A titlebar
/// accessory is laid out by the window instead, so it holds one position in both states.
///
/// Moving the window controls by hand rather than using the band does not survive a window
/// resize, measured: they snap straight back to 14pt.
struct TitlebarControls<Content: View>: NSViewRepresentable {
    @ViewBuilder var content: Content

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.isHidden = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let content = self.content
        let coordinator = context.coordinator

        // The window is not attached on the first layout pass, so this has to wait a turn.
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            coordinator.install(in: window, content: content)
        }
    }

    @MainActor
    final class Coordinator {
        private var hosting: NSHostingView<AnyView>?
        private var accessory: NSTitlebarAccessoryViewController?

        func install(in window: NSWindow, content: Content) {
            if window.toolbar == nil {
                let toolbar = NSToolbar(identifier: "overture.titlebar")
                toolbar.showsBaselineSeparator = false
                window.toolbar = toolbar
            }
            window.toolbarStyle = .unified

            if let hosting {
                hosting.rootView = AnyView(content)
                // Re-fit every time. The section title changes with the selection, and a
                // size taken once at install leaves a longer title clipped.
                hosting.frame.size = hosting.fittingSize
                return
            }

            let hosting = NSHostingView(rootView: AnyView(content))
            hosting.frame.size = hosting.fittingSize
            // An opaque hosting view would draw a grey rectangle behind these controls,
            // over the sidebar material that runs up through the title bar.
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor

            let accessory = NSTitlebarAccessoryViewController()
            accessory.view = hosting
            accessory.layoutAttribute = .leading

            window.addTitlebarAccessoryViewController(accessory)
            self.hosting = hosting
            self.accessory = accessory
        }
    }
}
