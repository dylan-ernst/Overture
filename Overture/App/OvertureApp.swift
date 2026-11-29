import SwiftData
import SwiftUI

@main
struct OvertureApp: App {
    // The menu bar item is an AppKit `NSStatusItem` with an `NSPopover`, owned by the
    // delegate, so the only SwiftUI scene is the main window.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Overture", id: MainWindowView.windowID) {
            MainWindowView(environment: appDelegate.environment)
                // Height only. The minimum width depends on whether the sidebar is showing,
                // so `MainWindowView` sets it.
                .frame(minHeight: Theme.Size.minimumWindowHeight)
                .preferredColorScheme(appDelegate.environment.settings.appearance.colorScheme)
        }
        .modelContainer(appDelegate.environment.modelContainer)
        // The unified toolbar is what grows the band and centres the window controls in it.
        // The page title is its one item, so the system title stays hidden.
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1_020, height: 640)
    }
}

extension AppearancePreference {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
