import Foundation

enum TerminationOutcome: Sendable, Equatable {
    /// The process handled SIGTERM and exited on its own.
    case exitedGracefully
    /// The process ignored SIGTERM and was killed.
    case forceKilled
    /// The process ignored SIGTERM and escalation was not allowed.
    case stillRunning
}

enum ProcessControlError: Error, LocalizedError, Equatable {
    case blocked(reason: String)
    case noSuchProcess(Int32)
    case notPermitted(Int32)
    case signalFailed(Int32, code: Int32)

    var errorDescription: String? {
        switch self {
        case .blocked(let reason): reason
        case .noSuchProcess(let pid): "Process \(pid) is no longer running."
        case .notPermitted(let pid): "macOS would not let Overture signal process \(pid)."
        case .signalFailed(let pid, let code): "Signalling process \(pid) failed with error \(code)."
        }
    }
}

protocol ProcessControlling: Sendable {
    func terminate(_ process: SystemProcess, escalate: Bool) async throws -> TerminationOutcome
    func isRunning(pid: Int32) -> Bool
}
