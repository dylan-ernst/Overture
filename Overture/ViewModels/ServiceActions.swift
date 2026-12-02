import AppKit
import Foundation
import Observation

/// The things a user can do to a running service: open it, copy it, stop it.
@MainActor
@Observable
final class ServiceActions {
    /// Set when a termination needs confirmation. The view presents it and calls back.
    var pendingTermination: DevService?

    /// How long to keep watching a port after a successful stop, and how often to look.
    /// launchd brings a `KeepAlive` job back in about 0.1s, so this is deliberately
    /// generous while staying short enough that a normal stop still feels immediate.
    private static let restartWatchWindow = Duration.milliseconds(600)
    private static let restartPollInterval = Duration.milliseconds(150)

    private let controller: ProcessControlling
    private let portScanner: PortScanning
    private let settings: AppSettings
    private let activity: ActivityLog

    init(
        controller: ProcessControlling,
        portScanner: PortScanning,
        settings: AppSettings,
        activity: ActivityLog
    ) {
        self.controller = controller
        self.portScanner = portScanner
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
        activity.record(.info, "Opened \(url.absoluteString).", about: .service(ActivityProject(service: service)))
    }

    func copy(_ text: String, describedAs description: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        activity.record(.info, "Copied \(description).", about: .service(nil))
    }

    /// Opens the project folder the service was started from. Separate from revealing the
    /// executable, which for a node server points into a toolchain directory nobody wants.
    func openProjectFolder(_ service: DevService) {
        guard let root = service.project?.root else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: root)])
        activity.record(.info, "Opened \(root) in Finder.", about: .service(ActivityProject(service: service)))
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

    /// Reports what actually happened rather than what was signalled.
    ///
    /// The process really did exit, but that is not the same as the service being stopped:
    /// anything supervising it puts it straight back on the same port under a new pid, and
    /// saying "stopped" then would be false.
    private func reportStop(of service: DevService, forced: Bool) async {
        let signalled = forced
            ? "\(service.displayName) on port \(service.port) ignored the stop request and was force quit"
            : "\(service.displayName) on port \(service.port) stopped"

        if let replacement = await replacementPID(for: service) {
            activity.record(
                .warning,
                "\(signalled), and PID \(replacement) took port \(service.port) straight back. "
                    + "Something is keeping it alive, such as a launchd job, pm2 or a container restart policy, "
                    + "so it has to be stopped through whatever manages it.",
                about: .service(ActivityProject(service: service))
            )
        } else {
            activity.record(forced ? .warning : .success, "\(signalled).", about: .service(ActivityProject(service: service)))
        }
    }

    /// A different process on the same port after a stop, or nil when the port stayed free.
    /// Polls a bounded number of times and stops at the first replacement it sees.
    private func replacementPID(for service: DevService) async -> Int32? {
        let attempts = max(1, Int(Self.restartWatchWindow / Self.restartPollInterval))

        for _ in 0..<attempts {
            try? await Task.sleep(for: Self.restartPollInterval)

            guard let ports = try? await portScanner.listeningPorts() else { continue }
            let replacement = ports.first {
                $0.port == service.port
                    && $0.networkProtocol == service.networkProtocol
                    && $0.pid != service.pid
            }
            if let replacement { return replacement.pid }
        }

        return nil
    }

    func terminate(_ service: DevService) async {
        pendingTermination = nil

        guard let process = service.process else {
            activity.record(.failure, "Overture could not read process \(service.pid), so it will not signal it.", about: .service(ActivityProject(service: service)))
            return
        }

        do {
            let outcome = try await controller.terminate(process, escalate: settings.forceQuitUnresponsive)
            switch outcome {
            case .exitedGracefully:
                await reportStop(of: service, forced: false)
            case .forceKilled:
                await reportStop(of: service, forced: true)
            case .stillRunning:
                activity.record(.warning, "\(service.displayName) on port \(service.port) is still running.", about: .service(ActivityProject(service: service)))
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            activity.record(.failure, message, about: .service(ActivityProject(service: service)))
        }
    }
}
