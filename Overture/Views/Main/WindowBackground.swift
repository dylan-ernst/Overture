import AppKit
import SwiftUI

/// Paints the window itself, which is what the unified toolbar band shows.
///
/// The toolbar is drawn by AppKit, so a SwiftUI background cannot reach behind it. Setting
/// the window's own colour is what makes the bar read a step lighter than the detail pane
/// below, which draws its own darker gradient over the content area.
struct WindowBackground: NSViewRepresentable {
    let color: Color

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.isHidden = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let color = self.color
        DispatchQueue.main.async {
            nsView.window?.backgroundColor = NSColor(color)
        }
    }
}
