import Foundation
import Observation

@MainActor
@Observable
final class ProcessesViewModel {
    var query = ""
    var onlyProcessesWithPorts = true

    private let coordinator: ScanCoordinator
    private let currentUser: String

    init(coordinator: ScanCoordinator, currentUser: String = NSUserName()) {
        self.coordinator = coordinator
        self.currentUser = currentUser
    }

    var processes: [SystemProcess] {
        let snapshot = coordinator.snapshot
        let listeningPIDs = Set(coordinator.visibleServices.map(\.pid))
        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()

        return snapshot.processes
            .filter { process in
                guard process.user == currentUser else { return false }
                guard !onlyProcessesWithPorts || listeningPIDs.contains(process.pid) else { return false }
                guard !trimmed.isEmpty else { return true }
                return process.name.lowercased().contains(trimmed)
                    || process.commandLine.lowercased().contains(trimmed)
                    || String(process.pid).contains(trimmed)
            }
            .sorted { $0.cpuPercent > $1.cpuPercent }
    }

    func ports(for process: SystemProcess) -> [Int] {
        coordinator.snapshot.services
            .filter { $0.pid == process.pid }
            .map(\.port)
            .sorted()
    }
}
