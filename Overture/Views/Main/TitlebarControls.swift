import AppKit
import SwiftUI

/// Puts the sidebar toggle and refresh in the window's titlebar, pinned to its leading
/// edge beside the window controls, and makes that titlebar tall enough to hold them.
///
/// The unified toolbar is what grows the band: AppKit takes the titlebar from 28pt to 52pt
/// and centres the window controls in it, measured at 26pt below the window's top. The page
/// title is the toolbar's one item, and AppKit lays the toolbar out after this accessory, so
/// the title always clears these buttons. They are an accessory rather than toolbar items
/// because toolbar items belong to `NavigationSplitView` and can move with the sidebar:
/// with a full height sidebar a `.navigation` item sat at x 209 open against x 91 closed.
/// A titlebar accessory is laid out by the window, so it holds one position in every state.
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
            // SwiftUI builds the toolbar itself once the detail column declares an item.
            // This empty one is only the fallback that keeps the band if it ever does not.
            if window.toolbar == nil {
                let toolbar = NSToolbar(identifier: "overture.titlebar")
                toolbar.showsBaselineSeparator = false
                window.toolbar = toolbar
            }
            window.toolbarStyle = .unified

            if let hosting {
                hosting.rootView = AnyView(content)
                // Re-fit every time, so content that changes size is never clipped by a
                // size taken once at install.
                hosting.frame.size = hosting.fittingSize
                return
            }

            let hosting = NSHostingView(rootView: AnyView(content))
            hosting.frame.size = hosting.fittingSize
            // An opaque hosting view would draw its own rectangle behind these controls
            // instead of letting the bar's colour show through.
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
