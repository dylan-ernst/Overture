import Foundation
import Observation

@MainActor
@Observable
final class PortsViewModel {
    var query = ""
    var sort: ServiceSortOption = .port
    var ascending = true

    private let coordinator: ScanCoordinator

    init(coordinator: ScanCoordinator) {
        self.coordinator = coordinator
    }

    var services: [DevService] {
        ServiceFilter.apply(to: coordinator.visibleServices, query: query, sort: sort, ascending: ascending)
    }

    var hiddenBackgroundCount: Int {
        coordinator.backgroundServices.count
    }

    var conflictedPorts: Set<Int> {
        Set(coordinator.relevantConflicts.map(\.port))
    }

    var isEmptyBecauseOfSearch: Bool {
        services.isEmpty && !query.trimmingCharacters(in: .whitespaces).isEmpty
    }
}
