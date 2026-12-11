import Foundation

/// Runs one health check. Never throws: a check that cannot be made is itself the answer,
/// an unhealthy status saying why.
protocol HealthProbing: Sendable {
    func probe(_ check: HealthCheck) async -> HealthStatus
}
