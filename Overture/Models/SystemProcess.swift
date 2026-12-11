import Foundation

/// A running process, as reported by the process inspector.
struct SystemProcess: Identifiable, Hashable, Sendable {
    let pid: Int32
    let parentPID: Int32
    let user: String
    /// Percentage of one core, as `ps` reports it. 150.0 means one and a half cores.
    let cpuPercent: Double
    let residentMemoryBytes: UInt64
    let uptime: TimeInterval
    /// Absolute path of the executable, as `ps` reports `comm`.
    let executablePath: String
    /// Full command line, argv joined with spaces.
    let commandLine: String
    /// Process group id. A workspace service leads its own group, so everything it started
    /// shares this, which is how its children are counted toward it. Zero when unknown,
    /// which never matches a group Overture launched.
    var processGroup: Int32 = 0

    var id: Int32 { pid }

    var name: String {
        guard let slash = executablePath.lastIndex(of: "/") else { return executablePath }
        return String(executablePath[executablePath.index(after: slash)...])
    }

    /// True when launchd is this process's parent, which is what a service managed by
    /// `brew services` or a LaunchAgent looks like. It is a hint rather than proof: a
    /// process whose parent exited, such as one started with `nohup ... &`, is reparented
    /// to launchd too. Treated as "may restart on its own", never asserted as fact.
    var isLikelySupervised: Bool { parentPID == 1 }

    /// Arguments without the executable path, for display.
    var argumentsOnly: String {
        guard commandLine.hasPrefix(executablePath) else { return commandLine }
        return String(commandLine.dropFirst(executablePath.count)).trimmingCharacters(in: .whitespaces)
    }
}
