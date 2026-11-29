import Foundation

/// Where secret environment values live. Each service's secrets are grouped under its
/// `serviceID`, so removing a service can remove all of them in one call.
protocol SecretStoring: Sendable {
    func value(for key: String, service: UUID) throws -> String?
    func setValue(_ value: String, for key: String, service: UUID) throws
    func removeValue(for key: String, service: UUID) throws
    /// Removes every secret stored for one service.
    func removeAll(service: UUID) throws
}
