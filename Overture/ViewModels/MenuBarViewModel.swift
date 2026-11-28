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

    init(coordinator: ScanCoordinator, settings: AppSettings) {
        self.coordinator = coordinator
        self.settings = settings
    }

    private var matchingServices: [DevService] {
        ServiceFilter.apply(to: coordinator.visibleServices, query: query, sort: .port)
    }

    /// Recognized frameworks first, because those are the ones being worked on.
    var services: [DevService] {
        let all = matchingServices
        let recognized = all.filter { $0.framework != nil }
        let rest = all.filter { $0.framework == nil }
        return Array((recognized + rest).prefix(Self.visibleServiceLimit))
    }

    var hiddenServiceCount: Int {
        max(0, matchingServices.count - services.count)
    }

    var totalServiceCount: Int {
        coordinator.visibleServices.count
    }

    var conflicts: [PortConflict] { coordinator.relevantConflicts }

    var showsCount: Bool { settings.showPortCountInMenuBar }

    var isRefreshing: Bool { coordinator.isRefreshing }

    var lastErrorMessage: String? { coordinator.lastErrorMessage }
}
