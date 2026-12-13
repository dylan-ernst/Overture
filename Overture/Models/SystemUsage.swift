import Foundation

/// Physical memory split the way Activity Monitor splits it, in bytes.
struct MemoryReading: Equatable, Sendable {
    let total: UInt64
    /// Anonymous memory apps asked for, less what they marked purgeable.
    let app: UInt64
    /// Kernel memory that can never be paged out.
    let wired: UInt64
    /// What the compressor holds, after compression.
    let compressed: UInt64
    /// File contents kept around because the memory was free anyway. Reclaimed on demand.
    let cached: UInt64

    /// What Activity Monitor calls Memory Used.
    var used: UInt64 { app + wired + compressed }

    var free: UInt64 {
        let taken = used + cached
        return total > taken ? total - taken : 0
    }
}

/// The kernel's own judgement of whether memory is short, the same signal behind Activity
/// Monitor's pressure graph. A full bar alone is not one: macOS fills free memory with cache.
enum MemoryPressure: Int, Equatable, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4
}

/// Cumulative CPU time across every core since boot, in scheduler ticks. One reading says
/// nothing on its own; usage is the difference between two.
///
/// The kernel keeps these as 32-bit counters, which wrap on a long uptime (idle on ten cores
/// passes 2^32 ticks in about fifty days), so differences use wrapping subtraction.
struct CPUTicks: Equatable, Sendable {
    let user: UInt32
    let system: UInt32
    let idle: UInt32
    let nice: UInt32

    /// The share of the time between `earlier` and this reading spent in each state, or nil
    /// when no time has passed.
    func usage(since earlier: CPUTicks) -> CPUReading? {
        let user = Double(self.user &- earlier.user) + Double(self.nice &- earlier.nice)
        let system = Double(self.system &- earlier.system)
        let idle = Double(self.idle &- earlier.idle)
        let total = user + system + idle
        guard total > 0 else { return nil }
        return CPUReading(user: user / total, system: system / total)
    }
}

/// How busy every core was over one sampling interval, as fractions of all of them.
struct CPUReading: Equatable, Sendable {
    let user: Double
    let system: Double

    var busy: Double { min(1, user + system) }
}

/// One stretch of a usage bar: what it is, how much of the bar it takes, and what hovering
/// over it says.
struct UsageSegment: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// Share of the whole bar, 0 to 1.
    let fraction: Double
    /// The amount, already formatted: "6.21 GB", "12%".
    let amount: String
    /// One short line on what it is.
    let explanation: String
    /// Strength of the bar's one colour, strongest first. Nil for the empty part of the
    /// bar, which is drawn as the track itself.
    let shade: Int?
}

/// A bar's worth of segments, with the headline number shown beside it.
struct UsageBreakdown: Equatable, Sendable {
    let title: String
    let summary: String
    let segments: [UsageSegment]
}

extension UsageBreakdown {
    /// Every core on this Mac, with the user's own projects drawn out of the user share.
    ///
    /// `projectCPUPercent` comes from `ps`, which counts percent of one core, so it is spread
    /// over every core first. It is a longer average than this reading's interval, so it is
    /// capped at the user share it is part of rather than trusted to fit inside it.
    static func cpu(_ reading: CPUReading, projectCPUPercent: Double, coreCount: Int) -> UsageBreakdown {
        let cores = Double(max(1, coreCount))
        let projects = min(reading.user, max(0, projectCPUPercent) / 100 / cores)
        let otherUser = max(0, reading.user - projects)
        let system = min(reading.system, 1 - reading.user)
        let idle = max(0, 1 - projects - otherUser - system)

        return UsageBreakdown(
            title: "CPU",
            summary: percent(reading.busy),
            segments: [
                UsageSegment(id: "projects", name: "Your projects", fraction: projects, amount: percent(projects),
                             explanation: "Development services Overture shows", shade: 0),
                UsageSegment(id: "apps", name: "Other processes", fraction: otherUser, amount: percent(otherUser),
                             explanation: "Every other app and background process", shade: 1),
                UsageSegment(id: "system", name: "System", fraction: system, amount: percent(system),
                             explanation: "Time in the macOS kernel, not any one process", shade: 2),
                UsageSegment(id: "idle", name: "Idle", fraction: idle, amount: percent(idle),
                             explanation: "Across all \(Int(cores)) cores", shade: nil),
            ]
        )
    }

    /// All of physical memory, with the user's own projects drawn out of app memory.
    ///
    /// Resident size counts shared pages in every process that maps them, so the project
    /// total is capped at app memory rather than allowed to overflow it.
    static func memory(_ reading: MemoryReading, projectBytes: UInt64) -> UsageBreakdown {
        let total = Double(max(1, reading.total))
        let projects = min(projectBytes, reading.app)
        let apps = reading.app - projects

        func segment(_ id: String, _ name: String, _ bytes: UInt64, _ explanation: String, _ shade: Int?) -> UsageSegment {
            UsageSegment(id: id, name: name, fraction: Double(bytes) / total, amount: Format.memory(bytes),
                         explanation: explanation, shade: shade)
        }

        return UsageBreakdown(
            title: "Memory",
            summary: "\(String(format: "%.1f", gigabytes(reading.used))) of \(String(format: "%.0f", gigabytes(reading.total))) GB",
            segments: [
                segment("projects", "Your projects", projects, "Development services Overture shows", 0),
                segment("apps", "Other processes", apps, "Every other app and background process", 1),
                segment("wired", "Wired", reading.wired, "Kept by macOS, never paged out", 2),
                segment("compressed", "Compressed", reading.compressed, "Squeezed to make room", 3),
                segment("cached", "Cached files", reading.cached, "Reclaimed as soon as it is needed", 4),
                segment("free", "Free", reading.free, "Not in use", nil),
            ]
        )
    }

    private static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    /// The headline reads "13.2 of 16 GB", short enough for one line beside the bar in the
    /// popover. Physical memory is a whole number of gigabytes, so it needs no decimal.
    private static func gigabytes(_ bytes: UInt64) -> Double {
        Double(bytes) / 1_073_741_824
    }
}
