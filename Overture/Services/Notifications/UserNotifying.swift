import Foundation
import UserNotifications

/// Whether macOS will show Overture's notifications.
enum NotificationPermission: Equatable, Sendable {
    /// Never asked. Asked the first time there is something to show.
    case notDetermined
    case allowed
    /// Turned off in System Settings > Notifications, which only the user can change.
    case denied
}

/// The system notification centre, behind a protocol so tests never post a real banner.
protocol UserNotifying: Sendable {
    func permission() async -> NotificationPermission
    /// Shows the system prompt. True when the user allowed notifications.
    func requestPermission() async throws -> Bool
    func deliver(title: String, body: String) async throws
}

/// `UNUserNotificationCenter`, with banners shown even while Overture is the active app.
///
/// Without the delegate, macOS drops a notification posted while the main window is in
/// front, which is exactly when a crash in a workspace the user is looking at happens.
final class SystemUserNotifier: NSObject, UserNotifying, UNUserNotificationCenterDelegate {
    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func permission() async -> NotificationPermission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .authorized, .provisional: .allowed
        @unknown default: .denied
        }
    }

    func requestPermission() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func deliver(title: String, body: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try await UNUserNotificationCenter.current().add(request)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
