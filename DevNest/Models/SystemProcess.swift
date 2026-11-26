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

    var id: Int32 { pid }

    var name: String {
        guard let slash = executablePath.lastIndex(of: "/") else { return executablePath }
        return String(executablePath[executablePath.index(after: slash)...])
    }

    /// Arguments without the executable path, for display.
    var argumentsOnly: String {
        guard commandLine.hasPrefix(executablePath) else { return commandLine }
        return String(commandLine.dropFirst(executablePath.count)).trimmingCharacters(in: .whitespaces)
    }
}
