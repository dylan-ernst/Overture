import SwiftData
import SwiftUI

@main
struct OvertureApp: App {
    @State private var environment: AppEnvironment

    init() {
        let environment = AppEnvironment.live()
        environment.start()
        _environment = State(initialValue: environment)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(environment: environment)
        } label: {
            MenuBarLabel(viewModel: MenuBarViewModel(
                coordinator: environment.coordinator,
                settings: environment.settings
            ))
        }
        .menuBarExtraStyle(.window)

        Window("Overture", id: MainWindowView.windowID) {
            MainWindowView(environment: environment)
                .frame(
                    minWidth: Theme.Size.minimumWindowWidth,
                    minHeight: Theme.Size.minimumWindowHeight
                )
                .preferredColorScheme(environment.settings.appearance.colorScheme)
                .onAppear { AppActivationController.windowDidOpen() }
                .onDisappear { AppActivationController.windowDidClose() }
        }
        .modelContainer(environment.modelContainer)
        // The band and its centred window controls come from the empty unified toolbar
        // that `TitlebarControls` installs.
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
