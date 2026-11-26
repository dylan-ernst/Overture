import AppKit
import Foundation
import Observation

/// The things a user can do to a running service: open it, copy it, stop it.
@MainActor
@Observable
final class ServiceActions {
    /// Set when a termination needs confirmation. The view presents it and calls back.
    var pendingTermination: DevService?

    private let controller: ProcessControlling
    private let settings: AppSettings
    private let activity: ActivityLog

    init(controller: ProcessControlling, settings: AppSettings, activity: ActivityLog) {
        self.controller = controller
        self.settings = settings
        self.activity = activity
    }

    func url(for service: DevService) -> URL? {
        guard service.isWebReachable else { return nil }
        let scheme = settings.openUsingHTTPS ? "https" : "http"
        return URL(string: "\(scheme)://localhost:\(service.port)")
    }

    func openInBrowser(_ service: DevService) {
        guard let url = url(for: service) else { return }
        NSWorkspace.shared.open(url)
        activity.record(.info, "Opened \(url.absoluteString).")
    }

    func copy(_ text: String, describedAs description: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        activity.record(.info, "Copied \(description).")
    }

    /// Opens the project folder the service was started from. Separate from revealing the
    /// executable, which for a node server points into a toolchain directory nobody wants.
    func openProjectFolder(_ service: DevService) {
        guard let root = service.project?.root else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: root)])
        activity.record(.info, "Opened \(root) in Finder.")
    }

    func revealInFinder(_ service: DevService) {
        guard let path = service.process?.executablePath, !path.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// Asks for confirmation when the setting is on, otherwise stops the service straight away.
    func requestTermination(of service: DevService) async {
        if settings.confirmBeforeTerminating {
            pendingTermination = service
        } else {
            await terminate(service)
        }
    }

    func terminate(_ service: DevService) async {
        pendingTermination = nil

        guard let process = service.process else {
            activity.record(.failure, "DevNest could not read process \(service.pid), so it will not signal it.")
            return
        }

        do {
            let outcome = try await controller.terminate(process, escalate: settings.forceQuitUnresponsive)
            switch outcome {
            case .exitedGracefully:
                activity.record(.success, "\(service.displayName) on port \(service.port) stopped.")
            case .forceKilled:
                activity.record(.warning, "\(service.displayName) on port \(service.port) ignored the stop request and was force quit.")
            case .stillRunning:
                activity.record(.warning, "\(service.displayName) on port \(service.port) is still running.")
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            activity.record(.failure, message)
        }
    }
}
