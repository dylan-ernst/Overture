import Foundation
import Observation
import ServiceManagement

/// Where Overture stands as a login item, as macOS reports it.
enum LoginItemStatus: Equatable, Sendable {
    case enabled
    case disabled
    /// Registered, but the user switched it off in System Settings > Login Items, so macOS
    /// will not open it until it is allowed there.
    case requiresApproval
    /// macOS cannot find the app to register, which happens to a build run from a place it
    /// does not track.
    case notFound
}

/// The one call into the system's login item store, so tests can stand in for it.
@MainActor
protocol LoginItemControlling {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

/// The app itself as a login item, through `SMAppService.mainApp` (macOS 13 and later).
@MainActor
struct MainAppLoginItem: LoginItemControlling {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        case .notRegistered: .disabled
        @unknown default: .disabled
        }
    }

    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Open at login, read from macOS rather than kept in UserDefaults.
///
/// The user can remove Overture in System Settings > Login Items at any time, so a stored
/// flag would drift from the truth. The switch always shows what macOS will actually do.
@MainActor
@Observable
final class LaunchAtLogin {
    private(set) var status: LoginItemStatus
    /// Why the last change did not take, shown under the switch until the next attempt.
    private(set) var lastError: String?

    private let item: LoginItemControlling
    private let activity: ActivityLog

    init(item: LoginItemControlling = MainAppLoginItem(), activity: ActivityLog) {
        self.item = item
        self.activity = activity
        self.status = item.status
    }

    /// On means macOS will open it, or will once it is allowed in System Settings.
    var isOn: Bool { status == .enabled || status == .requiresApproval }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isOn else { return }
        do {
            if enabled {
                try item.register()
            } else {
                try item.unregister()
            }
            lastError = nil
            activity.record(.info, enabled ? "Overture will open at login." : "Overture will no longer open at login.", about: .system)
        } catch {
            lastError = error.localizedDescription
            activity.record(.failure, "Open at login could not be \(enabled ? "turned on" : "turned off"). \(error.localizedDescription)", about: .system)
        }
        refresh()
    }

    /// Re-reads macOS, for when the user may have changed it in System Settings meanwhile.
    func refresh() {
        status = item.status
    }

    func openSystemSettings() {
        item.openSystemSettings()
    }
}
