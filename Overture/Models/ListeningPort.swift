import Foundation

/// A single listening socket discovered on the machine.
///
/// One process can own several of these for the same port (IPv4 and IPv6),
/// so this is the raw finding, not what the interface shows.
struct ListeningPort: Identifiable, Hashable, Sendable {
    let port: Int
    /// Numeric bind address as reported by the scanner: "127.0.0.1", "::1", "*".
    let address: String
    let networkProtocol: NetworkProtocolKind
    let pid: Int32
    /// Process name as reported by the scanner. The process inspector gives a better one.
    let processName: String

    var id: String { "\(networkProtocol.rawValue):\(address):\(port):\(pid)" }

    var isWildcardAddress: Bool { address == "*" || address == "0.0.0.0" || address == "::" }

    var isLoopback: Bool { address == "127.0.0.1" || address == "::1" || address == "localhost" }
}
