import Foundation

/// Recent CPU readings for each listening process, one per scan, for the overview's
/// sparklines.
///
/// Keyed by `DevService.id`, which includes the pid, so a server that restarts starts a new
/// line rather than continuing the old process's. Bounded twice: a fixed number of readings
/// per process, and a process that stops listening is dropped on the next scan.
struct CPUHistory: Equatable, Sendable {
    nonisolated static let defaultCapacity = 30

    private(set) var samples: [String: [Double]] = [:]
    let capacity: Int

    init(capacity: Int = defaultCapacity) {
        precondition(capacity > 0, "A history must hold at least one reading.")
        self.capacity = capacity
    }

    /// Adds this scan's reading for every service and forgets services that are gone.
    mutating func record(_ services: [DevService]) {
        var next: [String: [Double]] = [:]
        next.reserveCapacity(services.count)

        for service in services {
            var line = samples[service.id] ?? []
            line.append(service.cpuPercent)
            if line.count > capacity {
                line.removeFirst(line.count - capacity)
            }
            next[service.id] = line
        }
        samples = next
    }

    /// Oldest first. Empty for a service that has not been seen by a scan yet.
    func values(for serviceID: String) -> [Double] {
        samples[serviceID] ?? []
    }
}
