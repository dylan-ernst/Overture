import Foundation

/// Transport protocol a socket is bound to.
enum NetworkProtocolKind: String, Sendable, Hashable, CaseIterable {
    case tcp = "TCP"
    case udp = "UDP"

    var displayName: String { rawValue }
}
