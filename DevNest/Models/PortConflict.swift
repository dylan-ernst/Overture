import Foundation

/// Two or more distinct processes listening on the same port number.
struct PortConflict: Identifiable, Hashable, Sendable {
    let port: Int
    let services: [DevService]

    var id: Int { port }

    var summary: String {
        services.map(\.displayName).joined(separator: " and ")
    }
}
