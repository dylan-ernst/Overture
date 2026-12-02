import Foundation

/// A command Overture runs. There is no shell involved anywhere: the executable is an
/// absolute path and arguments are passed as an array, so nothing here can be injected into.
struct Command: Sendable, Hashable {
    let executableURL: URL
    let arguments: [String]
    let timeout: Duration
    /// Variables set on top of Overture's own environment, for a tool that looks up its
    /// helpers on `PATH` (docker's credential helpers). Nil leaves the environment as is.
    let environment: [String: String]?

    init(path: String, arguments: [String], timeout: Duration = .seconds(10), environment: [String: String]? = nil) {
        self.executableURL = URL(fileURLWithPath: path)
        self.arguments = arguments
        self.timeout = timeout
        self.environment = environment
    }
}

struct CommandResult: Sendable {
    let exitCode: Int32
    let standardOutput: String
    let standardError: String

    var succeeded: Bool { exitCode == 0 }
}

enum CommandError: Error, LocalizedError, Equatable {
    case executableMissing(String)
    case launchFailed(String)
    case timedOut(String)

    var errorDescription: String? {
        switch self {
        case .executableMissing(let path): "\(path) is not available on this machine."
        case .launchFailed(let reason): "The command could not be started: \(reason)"
        case .timedOut(let path): "\(path) did not finish in time and was stopped."
        }
    }
}

protocol CommandRunning: Sendable {
    func run(_ command: Command) async throws -> CommandResult
}

/// Runs a command with `Foundation.Process`, reading both pipes concurrently so a
/// chatty tool cannot deadlock on a full pipe buffer, and stopping it on timeout.
struct SystemCommandRunner: CommandRunning {
    func run(_ command: Command) async throws -> CommandResult {
        let path = command.executableURL.path
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw CommandError.executableMissing(path)
        }

        let process = Process()
        process.executableURL = command.executableURL
        process.arguments = command.arguments
        process.standardInput = FileHandle.nullDevice
        if let overrides = command.environment {
            process.environment = ProcessInfo.processInfo.environment.merging(overrides) { _, new in new }
        }

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        // Installed before launch so a process that exits immediately still resumes the waiter.
        let exit = Waiter()
        process.terminationHandler = { _ in exit.signal() }

        do {
            try process.run()
        } catch {
            throw CommandError.launchFailed(error.localizedDescription)
        }

        let processBox = UncheckedBox(process)
        let timedOut = AtomicFlag()
        let timeoutTask = Task {
            try await Task.sleep(for: command.timeout)
            if processBox.value.isRunning {
                timedOut.set()
                processBox.value.terminate()
            }
        }

        async let outputData = Self.readToEnd(outputPipe.fileHandleForReading)
        async let errorData = Self.readToEnd(errorPipe.fileHandleForReading)

        await exit.wait()
        timeoutTask.cancel()

        let output = String(decoding: await outputData, as: UTF8.self)
        let errorText = String(decoding: await errorData, as: UTF8.self)

        if timedOut.isSet {
            throw CommandError.timedOut(path)
        }

        return CommandResult(
            exitCode: process.terminationStatus,
            standardOutput: output,
            standardError: errorText
        )
    }

    private static func readToEnd(_ handle: FileHandle) async -> Data {
        let box = UncheckedBox(handle)
        return await Task.detached(priority: .utility) {
            (try? box.value.readToEnd()) ?? Data()
        }.value
    }
}

/// Carries a non-Sendable Foundation type across a task boundary. Every use in this file
/// touches the value from one task at a time.
private final class UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

private final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func set() {
        lock.lock()
        flag = true
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }
}

/// One-shot resume that works whether the signal arrives before or after the wait.
private final class Waiter: @unchecked Sendable {
    private let lock = NSLock()
    private var signalled = false
    private var continuation: CheckedContinuation<Void, Never>?

    func signal() {
        lock.lock()
        signalled = true
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume()
    }

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if signalled {
                lock.unlock()
                continuation.resume()
                return
            }
            self.continuation = continuation
            lock.unlock()
        }
    }
}
