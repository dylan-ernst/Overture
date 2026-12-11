import Foundation

/// CPU and memory added up over a set of processes: one workspace service and everything it
/// started, or a whole workspace.
struct ResourceUsage: Equatable, Sendable {
    /// Percentage of one core, summed, so a busy workspace can read above 100%.
    var cpuPercent: Double = 0
    var memoryBytes: UInt64 = 0
    var processCount: Int = 0

    static let zero = ResourceUsage()

    static func + (lhs: ResourceUsage, rhs: ResourceUsage) -> ResourceUsage {
        ResourceUsage(
            cpuPercent: lhs.cpuPercent + rhs.cpuPercent,
            memoryBytes: lhs.memoryBytes + rhs.memoryBytes,
            processCount: lhs.processCount + rhs.processCount
        )
    }

    /// What each running service uses, keyed by `serviceID`. A service leads its own process
    /// group, so every process in that group is counted toward it, which is what makes
    /// `npm run dev` read as the node server it started rather than the idle shell above it.
    /// A service with no process in the scan yet is left out rather than shown as zero, so a
    /// row never claims a just-started service is using nothing.
    static func perService(groups: [UUID: Int32], processes: [SystemProcess]) -> [UUID: ResourceUsage] {
        let services = Dictionary(groups.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        var usage: [UUID: ResourceUsage] = [:]
        // Zero is "unknown" on a process and never a group Overture launched.
        for process in processes where process.processGroup > 0 {
            guard let id = services[process.processGroup] else { continue }
            usage[id, default: .zero] = usage[id, default: .zero] + ResourceUsage(
                cpuPercent: process.cpuPercent,
                memoryBytes: process.residentMemoryBytes,
                processCount: 1
            )
        }
        return usage
    }

    /// The sum over a workspace's services, or nil when none of them has been measured.
    static func total(of serviceIDs: some Sequence<UUID>, in usage: [UUID: ResourceUsage]) -> ResourceUsage? {
        let measured = serviceIDs.compactMap { usage[$0] }
        guard !measured.isEmpty else { return nil }
        return measured.reduce(.zero, +)
    }
}
