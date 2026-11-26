import Foundation
import Observation

@MainActor
@Observable
final class PortsViewModel {
    var query = ""
    var sort: ServiceSortOption = .port
    var ascending = true

    private let coordinator: ScanCoordinator
    private let settings: AppSettings
    private let currentUser: String

    init(coordinator: ScanCoordinator, settings: AppSettings, currentUser: String = NSUserName()) {
        self.coordinator = coordinator
        self.settings = settings
        self.currentUser = currentUser
    }

    var services: [DevService] {
        ServiceFilter.apply(
            to: coordinator.snapshot.services,
            query: query,
            includeSystemPorts: settings.showSystemPorts,
            currentUser: currentUser,
            sort: sort,
            ascending: ascending
        )
    }

    var conflictedPorts: Set<Int> {
        Set(coordinator.snapshot.conflicts.map(\.port))
    }

    var isEmptyBecauseOfSearch: Bool {
        services.isEmpty && !query.trimmingCharacters(in: .whitespaces).isEmpty
    }
}
