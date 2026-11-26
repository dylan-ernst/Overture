import Foundation

/// A listening port joined to the process that owns it and the framework behind it.
/// This is the unit the interface shows.
struct DevService: Identifiable, Hashable, Sendable {
    let port: Int
    let networkProtocol: NetworkProtocolKind
    /// Every address this process listens on for this port, best first.
    let addresses: [String]
    let pid: Int32
    let fallbackProcessName: String
    let process: SystemProcess?
    let framework: DetectedFramework?
    /// The project this service was started from, when its working directory is inside one.
    let project: ProjectLocation?

    var id: String { "\(networkProtocol.rawValue):\(port):\(pid)" }

    var processName: String { process?.name ?? fallbackProcessName }

    /// The project name when we know it, because that is what the developer calls this
    /// server. Falls back to the framework, then to the real process name.
    var displayName: String { project?.displayName ?? framework?.displayName ?? processName }

    /// Framework name when we are confident, otherwise the real process name. Shown
    /// alongside `displayName` so naming the project does not hide what is running.
    var technologyName: String { framework?.displayName ?? processName }

    var symbolName: String { framework?.symbolName ?? "terminal.fill" }

    var tone: AccentTone { framework?.tone ?? .gray }

    var isWebReachable: Bool {
        networkProtocol == .tcp && (framework?.isWebReachable ?? true)
    }

    var localURL: URL? {
        guard isWebReachable else { return nil }
        return URL(string: "http://localhost:\(port)")
    }

    var cpuPercent: Double { process?.cpuPercent ?? 0 }

    var residentMemoryBytes: UInt64 { process?.residentMemoryBytes ?? 0 }

    var uptime: TimeInterval { process?.uptime ?? 0 }

    /// Text the search field matches against.
    var searchHaystack: String {
        [
            displayName, technologyName, processName,
            String(port), String(pid),
            project?.root ?? "", process?.commandLine ?? "",
        ]
        .joined(separator: " ")
        .lowercased()
    }
}
