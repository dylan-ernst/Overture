import AppKit

/// Overture lives in the menu bar, so it ships as an accessory app with no Dock icon.
/// While the main window is open it becomes a regular app, which is what gives the window
/// a real app menu and standard keyboard shortcuts.
@MainActor
enum AppActivationController {
    private static var openWindowCount = 0

    static func windowDidOpen() {
        openWindowCount += 1
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func windowDidClose() {
        openWindowCount = max(0, openWindowCount - 1)
        guard openWindowCount == 0 else { return }
        NSApp.setActivationPolicy(.accessory)
    }
}
