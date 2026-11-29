import AppKit

/// Overture lives in the menu bar, so it ships as an accessory app with no Dock icon.
/// While the main window is open it becomes a regular app, which is what gives the window
/// a real app menu and standard keyboard shortcuts.
///
/// Driven by the window itself rather than by the view's `onAppear` and `onDisappear`:
/// a `Window` scene keeps its content alive when it closes, so neither fires again after
/// the first open, measured in a probe of the same scene.
@MainActor
final class AppActivationController: NSObject {
    override init() {
        super.init()
        // Selector based, so AppKit drops the registration when this object goes away and
        // there is no token to keep and release.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
    }

    func mainWindowWillOpen() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// AppKit posts this on the main thread, as the window closes.
    @objc private func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow)?.identifier?.rawValue == MainWindowView.windowID else { return }
        NSApp.setActivationPolicy(.accessory)
    }
}
