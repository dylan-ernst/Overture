import AppKit

/// Owns everything that has to exist for the whole life of the app: the environment, the
/// menu bar item, and the Dock icon policy.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let environment = AppEnvironment.live()

    private let activation = AppActivationController()
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started here rather than from a view, so the menu bar count is right before the
        // popover is first opened.
        environment.start()
        statusItem = StatusItemController(environment: environment, activation: activation)
        closeLaunchWindow()
    }

    /// With no `MenuBarExtra` scene, SwiftUI opens the main window at launch, and macOS 14
    /// has no scene modifier to stop it (`defaultLaunchBehavior` is macOS 15). Closing it
    /// here is early enough that the window server never shows it, measured in a probe.
    private func closeLaunchWindow() {
        for window in NSApp.windows where window.identifier?.rawValue == MainWindowView.windowID {
            window.close()
        }
    }

    /// Closing the main window must leave Overture running in the menu bar. Without this
    /// a sole `Window` scene quits the app when it closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Services Overture started live in their own process groups and would outlive it,
    /// untracked, so quitting asks to stop them first. Leaving them running is not offered:
    /// a relaunched Overture would have no record that they were its own.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let runner = environment.runner
        let count = runner.activeCount
        guard count > 0 else { return .terminateNow }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = count == 1
            ? "Stop 1 running service and quit?"
            : "Stop \(count) running services and quit?"
        alert.informativeText = "Overture started them and can only stop what it is tracking. Anything that has not stopped after a few seconds is force quit."
        alert.addButton(withTitle: "Stop and Quit")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }

        Task {
            await runner.stopAll(escalate: true)
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
