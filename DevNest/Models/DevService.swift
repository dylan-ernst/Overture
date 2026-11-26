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

    var id: String { "\(networkProtocol.rawValue):\(port):\(pid)" }

    var processName: String { process?.name ?? fallbackProcessName }

    /// Framework name when we are confident, otherwise the real process name.
    var displayName: String { framework?.displayName ?? processName }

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
        [displayName, processName, String(port), String(pid), process?.commandLine ?? ""]
            .joined(separator: " ")
            .lowercased()
    }
}
