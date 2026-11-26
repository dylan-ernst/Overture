import Foundation
import Observation

/// Drives the dropdown. Deliberately a short list: the menu bar is for the thing you need
/// right now, and the main window is where everything lives.
@MainActor
@Observable
final class MenuBarViewModel {
    var query = ""

    /// Keeps the dropdown one glance tall. The rest is one click away in the main window.
    static let visibleServiceLimit = 8

    private let coordinator: ScanCoordinator
    private let settings: AppSettings
    private let currentUser: String

    init(coordinator: ScanCoordinator, settings: AppSettings, currentUser: String = NSUserName()) {
        self.coordinator = coordinator
        self.settings = settings
        self.currentUser = currentUser
    }

    private var developerServices: [DevService] {
        ServiceFilter.apply(
            to: coordinator.snapshot.services,
            query: query,
            includeSystemPorts: false,
            currentUser: currentUser,
            sort: .port
        )
    }

    /// Recognized frameworks first, because those are the ones being worked on.
    var services: [DevService] {
        let all = developerServices
        let recognized = all.filter { $0.framework != nil }
        let rest = all.filter { $0.framework == nil }
        return Array((recognized + rest).prefix(Self.visibleServiceLimit))
    }

    var hiddenServiceCount: Int {
        max(0, developerServices.count - services.count)
    }

    var totalServiceCount: Int {
        ServiceFilter.apply(
            to: coordinator.snapshot.services,
            query: "",
            includeSystemPorts: false,
            currentUser: currentUser
        ).count
    }

    var conflicts: [PortConflict] { coordinator.snapshot.conflicts }

    var showsCount: Bool { settings.showPortCountInMenuBar }

    var isRefreshing: Bool { coordinator.isRefreshing }

    var lastErrorMessage: String? { coordinator.lastErrorMessage }
}
