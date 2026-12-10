import Foundation

/// One Homebrew install on this Mac. Apple Silicon and Intel installs live side by side under
/// different prefixes, and each has its own services.
struct HomebrewInstallation: Identifiable, Sendable, Hashable {
    let prefix: String

    var id: String { prefix }
    var brewPath: String { "\(prefix)/bin/brew" }

    var title: String {
        switch prefix {
        case "/opt/homebrew": "Apple Silicon · /opt/homebrew"
        case "/usr/local": "Intel · /usr/local"
        default: prefix
        }
    }
}

/// One service as `brew services info --all --json` reported it.
struct HomebrewService: Identifiable, Sendable, Hashable {
    /// Homebrew's own status words. `none` means not loaded at all; `stopped` means loaded
    /// but exited cleanly; `error` means loaded and exited with a failure.
    enum Status: String, Sendable, Hashable {
        case started
        case scheduled
        case stopped
        case none
        case error
        case unknown
        case other
    }

    let name: String
    /// The install it belongs to, which is also the brew that controls it.
    let prefix: String
    let status: Status
    let isRunning: Bool
    let pid: Int32?
    let exitCode: Int?
    /// Who loaded it. "root" means it was started with sudo, which Overture never uses.
    let user: String?
    /// The launchd plist Homebrew installed.
    let plistPath: String?
    let command: String?
    let logPath: String?
    let errorLogPath: String?

    var id: String { "\(prefix):\(name)" }

    var isUp: Bool { isRunning || status == .started }

    /// Only `sudo brew services` can control a service root loaded.
    var needsRoot: Bool { user == "root" }

    var tone: AccentTone {
        if isUp { return .green }
        switch status {
        case .scheduled: return .blue
        case .error: return .red
        case .unknown, .other: return .orange
        case .started, .stopped, .none: return .gray
        }
    }

    var statusTitle: String {
        if isUp { return "Running" }
        switch status {
        case .scheduled: return "Scheduled"
        case .stopped: return "Exited"
        case .none: return "Stopped"
        case .error: return exitCode.map { "Failed, exit code \($0)" } ?? "Failed"
        case .started: return "Started"
        case .unknown, .other: return "Unknown state"
        }
    }

    /// The log to open: the error log when the service failed, otherwise its main log.
    var preferredLogPath: String? {
        status == .error ? (errorLogPath ?? logPath) : (logPath ?? errorLogPath)
    }
}
