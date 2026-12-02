import Foundation

/// Whether Docker can be used right now, as one honest answer for the screen to show.
enum DockerStatus: Sendable, Equatable {
    /// No docker CLI at any of the usual install paths.
    case notInstalled
    /// The CLI is there, but no daemon answers. `desktopAppURL` is set when Docker Desktop
    /// is installed, so the screen can offer to open it.
    case notRunning(desktopAppURL: URL?)
    /// The daemon answered with its version.
    case running(serverVersion: String)
    /// The CLI failed for a reason other than a stopped daemon, in Docker's own words.
    case unavailable(String)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

enum DockerContainerAction: String, Sendable, CaseIterable {
    case start
    case stop
    case restart

    var pastTense: String {
        switch self {
        case .start: "Started"
        case .stop: "Stopped"
        case .restart: "Restarted"
        }
    }
}

enum DockerComposeAction: String, Sendable, CaseIterable {
    case up
    case stop
    case restart
    case down

    /// After `docker compose`. `up` detaches, so the call returns once the project is up.
    var arguments: [String] {
        switch self {
        case .up: ["up", "--detach"]
        case .stop: ["stop"]
        case .restart: ["restart"]
        case .down: ["down"]
        }
    }

    var pastTense: String {
        switch self {
        case .up: "Brought up"
        case .stop: "Stopped"
        case .restart: "Restarted"
        case .down: "Took down"
        }
    }

    var progressTitle: String {
        switch self {
        case .up: "Starting"
        case .stop: "Stopping"
        case .restart: "Restarting"
        case .down: "Removing"
        }
    }
}

struct DockerCommandError: Error, LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

protocol DockerControlling: Sendable {
    func status() async -> DockerStatus
    func containers() async throws -> [DockerContainer]
    func perform(_ action: DockerContainerAction, on containerID: String) async throws
    func logs(of containerID: String, lines: Int) async throws -> [DockerLogLine]
    /// Resource use of every running container, keyed by id.
    func stats() async throws -> [String: DockerStats]
    func compose(_ action: DockerComposeAction, project: DockerComposeProject) async throws
}

/// Talks to Docker through its own CLI, at an absolute path with an argument array, so
/// nothing is ever built into a shell string. The CLI already knows which context and
/// socket to use (Docker Desktop, Colima, OrbStack), which a socket path guessed here would not.
struct DockerCLIClient: DockerControlling {
    let runner: CommandRunning
    let locator: DockerLocator

    /// `docker stop` waits ten seconds for the container before killing it, and restart does
    /// the same before starting again; this leaves room for both and a slow start.
    static let actionTimeout: Duration = .seconds(45)
    static let statusTimeout: Duration = .seconds(5)
    static let listTimeout: Duration = .seconds(10)
    /// `up` may pull or build images first.
    static let composeUpTimeout: Duration = .seconds(300)
    static let composeTimeout: Duration = .seconds(120)

    func status() async -> DockerStatus {
        guard let cli = locator.cliPath() else { return .notInstalled }

        let result: CommandResult
        do {
            result = try await runner.run(Command(
                path: cli,
                arguments: ["version", "--format", "{{.Server.Version}}"],
                timeout: Self.statusTimeout
            ))
        } catch CommandError.timedOut {
            // A daemon still booting can hold the socket open without answering.
            return .notRunning(desktopAppURL: locator.desktopAppURL())
        } catch {
            return .unavailable(error.localizedDescription)
        }

        let version = result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.succeeded, !version.isEmpty {
            return .running(serverVersion: version)
        }
        if DockerOutputParser.meansDaemonIsDown(result.standardError) {
            return .notRunning(desktopAppURL: locator.desktopAppURL())
        }
        return .unavailable(DockerOutputParser.failureMessage(
            from: result.standardError,
            fallback: "docker version exited with code \(result.exitCode)."
        ))
    }

    func containers() async throws -> [DockerContainer] {
        let result = try await run(["ps", "--all", "--no-trunc", "--format", "{{json .}}"], timeout: Self.listTimeout)
        return DockerOutputParser.containers(from: result.standardOutput)
    }

    func perform(_ action: DockerContainerAction, on containerID: String) async throws {
        try Self.validate(containerID)
        _ = try await run([action.rawValue, containerID], timeout: Self.actionTimeout)
    }

    func logs(of containerID: String, lines: Int) async throws -> [DockerLogLine] {
        try Self.validate(containerID)
        let result = try await run(
            ["logs", "--timestamps", "--tail", String(max(1, lines)), containerID],
            timeout: Self.listTimeout
        )
        return DockerOutputParser.logLines(
            standardOutput: result.standardOutput,
            standardError: result.standardError,
            limit: lines
        )
    }

    /// One sample, not a stream: `--no-stream` waits for Docker's first reading (about two
    /// seconds) and exits.
    func stats() async throws -> [String: DockerStats] {
        let result = try await run(["stats", "--no-stream", "--no-trunc", "--format", "{{json .}}"], timeout: Self.listTimeout)
        return DockerOutputParser.stats(from: result.standardOutput)
    }

    /// The project's own folder and files, from its labels, so `up` builds exactly what was
    /// there before. When the files are gone, every action but `up` still works by name, since
    /// Compose finds a project's containers by label.
    func compose(_ action: DockerComposeAction, project: DockerComposeProject) async throws {
        let arguments = try Self.composeArguments(action, project: project, fileExists: locator.exists)
        _ = try await run(arguments, timeout: action == .up ? Self.composeUpTimeout : Self.composeTimeout)
    }

    static func composeArguments(
        _ action: DockerComposeAction,
        project: DockerComposeProject,
        fileExists: (String) -> Bool
    ) throws -> [String] {
        guard isValidProjectName(project.name) else {
            throw DockerCommandError(message: "\"\(project.name)\" is not a Compose project name.")
        }

        var arguments = ["compose", "--project-name", project.name]
        let files = project.configFiles.filter { $0.hasPrefix("/") }
        let missing = files.filter { !fileExists($0) }

        if !files.isEmpty, missing.isEmpty {
            if let directory = project.workingDirectory, directory.hasPrefix("/") {
                arguments += ["--project-directory", directory]
            }
            for file in files {
                arguments += ["--file", file]
            }
        } else if action == .up {
            let reason = missing.first.map { "\($0) is missing" } ?? "its Compose file is not recorded on the containers"
            throw DockerCommandError(message: "\(project.name) cannot be brought up: \(reason).")
        }
        return arguments + action.arguments
    }

    /// Compose's own rule: lowercase letters, digits, dashes and underscores, starting with a
    /// letter or digit. It also keeps the name from ever reading as a flag.
    static func isValidProjectName(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter || first.isNumber else { return false }
        return name.allSatisfy { ($0.isLowercase || $0.isNumber || $0 == "-" || $0 == "_") && $0.isASCII }
    }

    /// Only ids from `docker ps` are ever passed, and those are hex. Checking it here means no
    /// other text can reach the CLI as a container, or be read by it as a flag.
    static func validate(_ containerID: String) throws {
        let isHex = !containerID.isEmpty && containerID.count <= 64
            && containerID.allSatisfy { $0.isHexDigit && !$0.isUppercase }
        guard isHex else {
            throw DockerCommandError(message: "\"\(containerID)\" is not a container id.")
        }
    }

    /// Docker runs its credential helpers (`docker-credential-desktop`) by name, and an app
    /// opened from Finder has only the system `PATH`, so a pull would fail to sign in. The
    /// CLI's own folder and both Homebrew prefixes come first.
    static func searchPath(forCLI cli: String) -> String {
        let folder = (cli as NSString).deletingLastPathComponent
        var seen = Set<String>()
        return [folder, "/usr/local/bin", "/opt/homebrew/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
            .filter { seen.insert($0).inserted }
            .joined(separator: ":")
    }

    /// Runs one docker command and turns a non-zero exit into an error carrying Docker's message.
    private func run(_ arguments: [String], timeout: Duration) async throws -> CommandResult {
        guard let cli = locator.cliPath() else {
            throw DockerCommandError(message: "The docker command line tool was not found.")
        }
        let result = try await runner.run(Command(
            path: cli,
            arguments: arguments,
            timeout: timeout,
            environment: ["PATH": Self.searchPath(forCLI: cli)]
        ))
        guard result.succeeded else {
            throw DockerCommandError(message: DockerOutputParser.failureMessage(
                from: result.standardError,
                fallback: "docker \(arguments[0]) exited with code \(result.exitCode)."
            ))
        }
        return result
    }
}
