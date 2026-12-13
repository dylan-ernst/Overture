import Foundation
import Observation

/// Turns the activity events marked as alerts into macOS notifications.
///
/// The code that records an event decides whether it is an alert; this decides whether it is
/// shown: the user's switches in Settings, the system permission, and a quiet period so a
/// service crashing in a loop is one banner rather than one a second.
@MainActor
@Observable
final class AlertNotifier {
    private(set) var permission: NotificationPermission = .notDetermined

    private let notifier: UserNotifying
    private let settings: AppSettings
    private let activity: ActivityLog
    /// The same alert about the same thing is shown at most once in this window.
    private let quietPeriod: TimeInterval
    private var lastShown: [String: Date] = [:]
    /// Each of these is said once in the activity list, not on every alert that follows.
    private var hasReportedDenied = false
    private var hasReportedFailure = false

    init(
        notifier: UserNotifying,
        settings: AppSettings,
        activity: ActivityLog,
        quietPeriod: TimeInterval = 60
    ) {
        self.notifier = notifier
        self.settings = settings
        self.activity = activity
        self.quietPeriod = quietPeriod
    }

    /// Starts listening to the activity list. The permission is only read here, never asked
    /// for: the prompt waits until there is a real alert to show.
    func start() {
        activity.alertHandler = { [weak self] event, kind in
            Task { await self?.handle(event, as: kind) }
        }
        Task { await refreshPermission() }
    }

    func refreshPermission() async {
        permission = await notifier.permission()
    }

    /// Asked from Settings, so the user can allow notifications before anything goes wrong.
    func requestPermission() async {
        _ = try? await notifier.requestPermission()
        await refreshPermission()
    }

    func handle(_ event: ActivityEvent, as kind: AlertKind) async {
        guard settings.isAlertEnabled(kind), claimQuietPeriod(for: event, kind: kind) else { return }
        guard await isAllowed() else { return }

        do {
            try await notifier.deliver(title: kind.title, body: event.message)
            hasReportedFailure = false
        } catch {
            if !hasReportedFailure {
                activity.record(.failure, "A notification could not be shown. \(error.localizedDescription)", about: .system)
            }
            hasReportedFailure = true
        }
    }

    // MARK: Private

    /// True when this alert has not been shown within the quiet period, and marks it shown.
    /// Old entries are dropped as new ones arrive, so the record stays as small as the
    /// number of distinct alerts in one quiet period.
    private func claimQuietPeriod(for event: ActivityEvent, kind: AlertKind) -> Bool {
        lastShown = lastShown.filter { event.date.timeIntervalSince($0.value) < quietPeriod }
        let key = "\(kind.rawValue)|\(event.message)"
        guard lastShown[key] == nil else { return false }
        lastShown[key] = event.date
        return true
    }

    /// Asks the first time there is something to show, and says once if macOS refuses.
    private func isAllowed() async -> Bool {
        if permission == .notDetermined {
            await refreshPermission()
        }
        if permission == .notDetermined {
            await requestPermission()
        }
        guard permission == .allowed else {
            if !hasReportedDenied {
                activity.record(.warning, "Notifications are turned off for Overture in System Settings, so alerts only appear here.", about: .system)
            }
            hasReportedDenied = true
            return false
        }
        hasReportedDenied = false
        return true
    }
}
