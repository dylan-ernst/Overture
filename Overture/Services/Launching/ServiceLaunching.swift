import Darwin
import Foundation

/// Everything needed to start one workspace service.
struct LaunchSpec: Sendable, Equatable {
    static let shellPath = "/bin/zsh"

    /// The command exactly as the user typed it.
    let command: String
    /// Absolute path the command starts in.
    let workingDirectory: String
    /// Added on top of Overture's own environment. The shell's startup files run after this
    /// is applied, so a value they export themselves still wins, exactly as in Terminal.
    let environment: [String: String]

    /// Login and interactive, so the shell reads `.zprofile` and `.zshrc` like a Terminal
    /// tab does. Login alone was measured to miss nvm, which installs itself in `.zshrc`:
    /// `npm run dev` then ran the system node instead of the one Terminal uses. With no
    /// terminal attached, zsh turns job control off, so a `&` inside the command stays in
    /// the service's process group rather than escaping it.
    var arguments: [String] { ["-l", "-i", "-c", command] }
}

/// How a service's process ended.
enum ServiceExit: Sendable, Equatable {
    case exited(code: Int32)
    case signalled(Int32)

    var succeeded: Bool { self == .exited(code: 0) }

    /// Decodes a `waitpid` status. The `WIFEXITED` family are C macros Swift cannot import.
    init(waitStatus status: Int32) {
        let signal = status & 0x7f
        self = signal == 0 ? .exited(code: (status >> 8) & 0xff) : .signalled(signal)
    }
}

enum LaunchError: Error, LocalizedError, Equatable {
    case pipeFailed(Int32)
    case spawnFailed(Int32)
    case refusedGroup(Int32)
    case signalFailed(group: Int32, code: Int32)

    var errorDescription: String? {
        switch self {
        case .pipeFailed(let code): "An output pipe could not be opened: \(String(cString: strerror(code)))."
        case .spawnFailed(let code): "The shell could not be started: \(String(cString: strerror(code)))."
        case .refusedGroup(let group): "Process group \(group) is not one Overture started, so it was not signalled."
        case .signalFailed(let group, let code): "Signalling process group \(group) failed: \(String(cString: strerror(code)))."
        }
    }
}

/// Starts services Overture owns and signals them as a group.
///
/// Every service leads its own process group, so the whole tree it starts (npm, then node,
/// then whatever node spawns) can be stopped with one signal, and nothing outside that
/// group can be reached by it.
protocol ServiceLaunching: Sendable {
    func launch(_ spec: LaunchSpec) throws -> LaunchedProcess
    /// Sends `signal` to every process in `group`. A group that is already gone is not an error.
    func signal(group: Int32, _ signal: Int32) throws
    func isGroupAlive(_ group: Int32) -> Bool
}

/// A running service as its launcher sees it: the process group it leads, the last of its
/// output, and how it ended.
///
/// Output is a bounded tail for now, enough to say why a service failed. Full log capture,
/// with standard output and error kept apart, is the next slice's job.
final class LaunchedProcess: @unchecked Sendable {
    static let tailLimit = 8 * 1024

    let pid: Int32
    /// The service leads its own group, so the group id is its pid. A process id cannot be
    /// reused while a group with that id still has members, so this stays safe to signal
    /// for as long as anything Overture started is still running in it.
    var processGroup: Int32 { pid }

    private let lock = NSLock()
    private var tail = Data()
    private var exit: ServiceExit?
    private var waiters: [CheckedContinuation<ServiceExit, Never>] = []

    init(pid: Int32) {
        self.pid = pid
    }

    /// The last `lines` non-empty lines the service printed, standard output and error together.
    func outputTail(lines: Int = 3) -> String {
        let bytes = lock.withLock { tail }
        let text = String(decoding: bytes, as: UTF8.self)
        let kept = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .suffix(lines)
        return kept.joined(separator: "\n")
    }

    /// Waits for the process Overture started to end. Others left in its group may outlive it.
    func exitStatus() async -> ServiceExit {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let exit {
                lock.unlock()
                continuation.resume(returning: exit)
                return
            }
            waiters.append(continuation)
            lock.unlock()
        }
    }

    func append(_ data: Data) {
        lock.withLock {
            tail.append(data)
            if tail.count > Self.tailLimit {
                tail.removeFirst(tail.count - Self.tailLimit)
            }
        }
    }

    func finish(_ status: ServiceExit) {
        lock.lock()
        exit = status
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        pending.forEach { $0.resume(returning: status) }
    }
}
