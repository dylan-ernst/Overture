import Darwin
import Foundation

/// Stops a process with the same signals a terminal would send: SIGTERM first so the
/// server can shut its sockets down, SIGKILL only if it refuses and the caller allows it.
struct SignalProcessController: ProcessControlling {
    private let guardrail: CriticalProcessGuard
    private let gracePeriod: Duration
    private let pollInterval: Duration

    init(
        guardrail: CriticalProcessGuard = CriticalProcessGuard(),
        gracePeriod: Duration = .seconds(3),
        pollInterval: Duration = .milliseconds(100)
    ) {
        self.guardrail = guardrail
        self.gracePeriod = gracePeriod
        self.pollInterval = pollInterval
    }

    func terminate(_ process: SystemProcess, escalate: Bool) async throws -> TerminationOutcome {
        if case .blocked(let reason) = guardrail.verdict(for: process) {
            throw ProcessControlError.blocked(reason: reason)
        }

        try send(SIGTERM, to: process.pid)

        if try await waitForExit(pid: process.pid) {
            return .exitedGracefully
        }

        guard escalate else { return .stillRunning }

        try send(SIGKILL, to: process.pid)
        return try await waitForExit(pid: process.pid) ? .forceKilled : .stillRunning
    }

    func isRunning(pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    private func send(_ signal: Int32, to pid: Int32) throws {
        guard kill(pid, signal) == 0 else {
            switch errno {
            case ESRCH: throw ProcessControlError.noSuchProcess(pid)
            case EPERM: throw ProcessControlError.notPermitted(pid)
            default: throw ProcessControlError.signalFailed(pid, code: errno)
            }
        }
    }

    /// Polls a bounded number of times rather than looping until the process happens to die.
    private func waitForExit(pid: Int32) async throws -> Bool {
        let attempts = max(1, Int(gracePeriod / pollInterval))
        for _ in 0..<attempts {
            if !isRunning(pid: pid) { return true }
            try await Task.sleep(for: pollInterval)
        }
        return !isRunning(pid: pid)
    }
}
