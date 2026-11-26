import Foundation

protocol WorkingDirectoryReading: Sendable {
    /// Working directory per pid, for the pids that the kernel will talk about.
    ///
    /// Pids that cannot be read are simply absent from the result rather than an error,
    /// because a process owned by another user is the normal case, not a failure.
    func workingDirectories(for pids: [Int32]) async throws -> [Int32: String]
}
