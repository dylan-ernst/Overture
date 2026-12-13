import Foundation

/// Which stretch of the usage bars a process fills. The ids match the bars' segment ids, so
/// the page and the bars can never disagree about where a process belongs.
enum UsageOwner: String, CaseIterable, Identifiable, Sendable {
    case projects
    case other = "apps"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .projects: "Your projects"
        case .other: "Other processes"
        }
    }

    /// The bars' shade for this owner.
    var shade: Int {
        switch self {
        case .projects: 0
        case .other: 1
        }
    }
}

/// One process on the CPU & Memory page.
struct ProcessUsageRow: Identifiable, Equatable, Sendable {
    let process: SystemProcess
    let owner: UsageOwner
    /// The project it belongs to, for a process behind one of the user's services.
    let projectName: String?
    /// Share of every core on the Mac, 0 to 1, so the rows add up to the CPU bar. `ps` itself
    /// reports percent of one core.
    let machineCPU: Double

    var id: Int32 { process.pid }
}

enum ProcessSort: String, CaseIterable, Identifiable, Sendable {
    case cpu = "CPU"
    case memory = "Memory"

    var id: String { rawValue }
}

enum ProcessUsage {
    /// Every process behind a service the user can see, with the project it serves. A
    /// service's whole process group counts, so a dev server's workers belong to it. Group 0
    /// is "unknown" and 1 is launchd's, so neither pulls anything in.
    static func projectMembers(of services: [DevService], in processes: [SystemProcess]) -> [Int32: String] {
        var members: [Int32: String] = [:]
        var groupNames: [Int32: String] = [:]
        for service in services {
            members[service.pid] = members[service.pid] ?? service.displayName
            if let group = service.process?.processGroup, group > 1 {
                groupNames[group] = groupNames[group] ?? service.displayName
            }
        }
        for process in processes {
            if members[process.pid] == nil, let name = groupNames[process.processGroup] {
                members[process.pid] = name
            }
        }
        return members
    }

    static func rows(processes: [SystemProcess], services: [DevService], coreCount: Int) -> [ProcessUsageRow] {
        let members = projectMembers(of: services, in: processes)
        let cores = Double(max(1, coreCount))
        return processes.map { process in
            let project = members[process.pid]
            return ProcessUsageRow(
                process: process,
                owner: project == nil ? .other : .projects,
                projectName: project,
                machineCPU: max(0, process.cpuPercent) / 100 / cores
            )
        }
    }

    /// The search, the owner filter and the sort. Ties fall back to the other measure, then
    /// the pid, so rows with equal figures do not swap places between scans.
    static func visible(
        _ rows: [ProcessUsageRow],
        owner: UsageOwner?,
        query: String,
        sort: ProcessSort
    ) -> [ProcessUsageRow] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = rows.filter { row in
            guard owner == nil || row.owner == owner else { return false }
            guard !needle.isEmpty else { return true }
            return row.process.name.lowercased().contains(needle)
                || row.process.commandLine.lowercased().contains(needle)
                || (row.projectName?.lowercased().contains(needle) ?? false)
                || String(row.process.pid) == needle
        }
        return filtered.sorted { lhs, rhs in
            let left = key(lhs, sort)
            let right = key(rhs, sort)
            if left.0 != right.0 { return left.0 > right.0 }
            if left.1 != right.1 { return left.1 > right.1 }
            return lhs.process.pid < rhs.process.pid
        }
    }

    private static func key(_ row: ProcessUsageRow, _ sort: ProcessSort) -> (Double, Double) {
        let cpu = row.machineCPU
        let memory = Double(row.process.residentMemoryBytes)
        return sort == .cpu ? (cpu, memory) : (memory, cpu)
    }
}
