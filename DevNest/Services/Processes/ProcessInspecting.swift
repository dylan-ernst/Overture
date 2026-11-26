import Foundation

protocol ProcessInspecting: Sendable {
    /// Every process visible to the current user, indexed by pid.
    func runningProcesses() async throws -> [Int32: SystemProcess]
}
