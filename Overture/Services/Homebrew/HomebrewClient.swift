import Foundation

enum HomebrewServiceAction: String, Sendable, CaseIterable {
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

    var progressTitle: String {
        switch self {
        case .start: "Starting"
        case .stop: "Stopping"
        case .restart: "Restarting"
        }
    }
}

/// Every install's services in one answer. An install that failed to answer keeps its
/// message here, so one broken brew never hides the other's services.
struct HomebrewListing: Sendable, Equatable {
    let installations: [HomebrewInstallation]
    let services: [HomebrewService]
    /// Keyed by install prefix.
    let failures: [String: String]

    /// Every install failed, so the empty list says nothing about what is installed.
    var allFailed: Bool {
        !installations.isEmpty && failures.count == installations.count
    }
}

struct HomebrewCommandError: Error, LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

protocol HomebrewControlling: Sendable {
    func listing() async -> HomebrewListing
    func perform(_ action: HomebrewServiceAction, on service: HomebrewService) async throws
}

/// Talks to Homebrew through `brew services`, at an absolute path with an argument array, so
/// nothing is ever built into a shell string. Each service goes to the brew of the install
/// it came from, since an Intel brew cannot control an Apple Silicon service and back.
struct HomebrewCLIClient: HomebrewControlling {
    let runner: CommandRunning
    let locator: HomebrewLocator

    /// Measured at about 0.9s on the build machine. The first run after an update may fetch
    /// Homebrew's API data, so this leaves room for that.
    static let listTimeout: Duration = .seconds(30)
    /// `stop` waits for launchd to take the job down, and `restart` does that and a start.
    static let actionTimeout: Duration = .seconds(60)

    func listing() async -> HomebrewListing {
        let installations = locator.installations()

        let results = await withTaskGroup(of: (String, Result<[HomebrewService], Error>).self) { group in
            for installation in installations {
                group.addTask {
                    do {
                        return (installation.prefix, .success(try await fetchServices(of: installation)))
                    } catch {
                        return (installation.prefix, .failure(error))
                    }
                }
            }
            var collected: [String: Result<[HomebrewService], Error>] = [:]
            for await (prefix, result) in group {
                collected[prefix] = result
            }
            return collected
        }

        var services: [HomebrewService] = []
        var failures: [String: String] = [:]
        // In install order, so the list does not reshuffle with whichever brew answered first.
        for installation in installations {
            switch results[installation.prefix] {
            case .success(let found)?:
                services += found
            case .failure(let error)?:
                failures[installation.prefix] = error.localizedDescription
            case nil:
                failures[installation.prefix] = "brew did not answer."
            }
        }
        return HomebrewListing(installations: installations, services: services, failures: failures)
    }

    func perform(_ action: HomebrewServiceAction, on service: HomebrewService) async throws {
        try Self.validate(service.name)
        if service.needsRoot {
            throw HomebrewCommandError(
                message: "\(service.name) was started with sudo, so only sudo brew services can \(action.rawValue) it. Overture never uses root."
            )
        }
        guard let installation = locator.installations().first(where: { $0.prefix == service.prefix }) else {
            throw HomebrewCommandError(message: "brew is no longer at \(service.prefix).")
        }
        _ = try await run(["services", action.rawValue, service.name], with: installation, timeout: Self.actionTimeout)
    }

    private func fetchServices(of installation: HomebrewInstallation) async throws -> [HomebrewService] {
        let result = try await run(["services", "info", "--all", "--json"], with: installation, timeout: Self.listTimeout)
        return try HomebrewOutputParser.services(from: result.standardOutput, prefix: installation.prefix)
    }

    /// Homebrew's formula naming: lowercase letters, digits and `@ . + - _`, starting with a
    /// letter or digit. Only names `brew services` listed are ever passed; checking here means
    /// no other text reaches brew as a formula, or is read by it as a flag.
    static func validate(_ name: String) throws {
        let allowed = Set("@.+-_")
        let isValid = name.count <= 128
            && name.first.map { $0.isLetter || $0.isNumber } == true
            && name.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || allowed.contains($0)) }
        guard isValid else {
            throw HomebrewCommandError(message: "\"\(name)\" is not a Homebrew service name.")
        }
    }

    /// The install's own folders first, so brew and `launchctl` resolve the same way they do
    /// in Terminal. Auto update is off because a status check must not turn into a download,
    /// and the hints are off because nobody reads them here.
    static func environment(for installation: HomebrewInstallation) -> [String: String] {
        [
            "PATH": ["\(installation.prefix)/bin", "\(installation.prefix)/sbin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
                .joined(separator: ":"),
            "HOMEBREW_NO_AUTO_UPDATE": "1",
            "HOMEBREW_NO_ENV_HINTS": "1",
        ]
    }

    /// Runs one brew command and turns a non-zero exit into an error carrying Homebrew's message.
    private func run(_ arguments: [String], with installation: HomebrewInstallation, timeout: Duration) async throws -> CommandResult {
        let result = try await runner.run(Command(
            path: installation.brewPath,
            arguments: arguments,
            timeout: timeout,
            environment: Self.environment(for: installation)
        ))
        guard result.succeeded else {
            throw HomebrewCommandError(message: HomebrewOutputParser.failureMessage(
                from: result.standardError,
                fallback: "brew \(arguments.prefix(2).joined(separator: " ")) exited with code \(result.exitCode)."
            ))
        }
        return result
    }
}
