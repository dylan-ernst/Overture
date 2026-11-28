import Foundation

/// Decides whether Overture is allowed to signal a process.
///
/// Overture never runs as root, so the kernel already refuses most of this. The guard exists
/// so the user sees a clear reason instead of a failed syscall, and so an accidental click
/// on a system process is stopped before a signal is ever sent.
struct CriticalProcessGuard: Sendable {
    enum Verdict: Sendable, Equatable {
        case allowed
        case blocked(reason: String)

        var isAllowed: Bool { self == .allowed }
    }

    /// Daemons that keep the desktop alive. Killing any of these logs the user out or worse.
    static let protectedNames: Set<String> = [
        "launchd", "kernel_task", "WindowServer", "loginwindow", "Finder", "Dock",
        "SystemUIServer", "coreaudiod", "cfprefsd", "distnoted", "UserEventAgent",
        "mds", "mds_stores", "mdworker", "securityd", "opendirectoryd", "notifyd",
        "powerd", "configd", "syslogd", "diskarbitrationd", "hidd", "sshd",
    ]

    /// Directories that only hold operating system binaries.
    static let protectedPathPrefixes: [String] = [
        "/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/",
    ]

    let currentUser: String
    let ownPID: Int32

    init(currentUser: String = NSUserName(), ownPID: Int32 = ProcessInfo.processInfo.processIdentifier) {
        self.currentUser = currentUser
        self.ownPID = ownPID
    }

    func verdict(for process: SystemProcess) -> Verdict {
        if process.pid <= 1 {
            return .blocked(reason: "Process \(process.pid) is a system process.")
        }

        if process.pid == ownPID {
            return .blocked(reason: "That is Overture itself.")
        }

        if process.user != currentUser {
            return .blocked(reason: "\(process.name) belongs to \(process.user), not to you.")
        }

        if Self.protectedNames.contains(process.name) {
            return .blocked(reason: "\(process.name) is a macOS system process.")
        }

        if let prefix = Self.protectedPathPrefixes.first(where: { process.executablePath.hasPrefix($0) }) {
            return .blocked(reason: "\(process.name) lives in \(prefix) and belongs to macOS.")
        }

        return .allowed
    }
}
