import Foundation
import Observation

enum AppearancePreference: String, CaseIterable, Sendable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

enum RefreshInterval: Int, CaseIterable, Sendable, Identifiable {
    case manual = 0
    case fast = 2
    case normal = 5
    case relaxed = 15
    case slow = 60

    var id: Int { rawValue }

    var displayName: String {
        switch self {
        case .manual: "Manual only"
        case .fast: "Every 2 seconds"
        case .normal: "Every 5 seconds"
        case .relaxed: "Every 15 seconds"
        case .slow: "Every minute"
        }
    }

    var duration: Duration? {
        self == .manual ? nil : .seconds(rawValue)
    }
}

/// User preferences, stored in UserDefaults.
///
/// Preferences are not project data, so they stay out of SwiftData, which owns workspaces.
@MainActor
@Observable
final class AppSettings {
    private enum Key {
        static let refreshInterval = "refreshInterval"
        static let confirmBeforeTerminating = "confirmBeforeTerminating"
        static let forceQuitUnresponsive = "forceQuitUnresponsive"
        static let openUsingHTTPS = "openUsingHTTPS"
        static let appearance = "appearance"
        static let showAllPorts = "showAllPorts"
        static let showPortCountInMenuBar = "showPortCountInMenuBar"
    }

    private let defaults: UserDefaults

    var refreshInterval: RefreshInterval {
        didSet { defaults.set(refreshInterval.rawValue, forKey: Key.refreshInterval) }
    }

    var confirmBeforeTerminating: Bool {
        didSet { defaults.set(confirmBeforeTerminating, forKey: Key.confirmBeforeTerminating) }
    }

    var forceQuitUnresponsive: Bool {
        didSet { defaults.set(forceQuitUnresponsive, forKey: Key.forceQuitUnresponsive) }
    }

    var openUsingHTTPS: Bool {
        didSet { defaults.set(openUsingHTTPS, forKey: Key.openUsingHTTPS) }
    }

    var appearance: AppearancePreference {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    /// Development work is the point of DevNest, so macOS daemons, sync agents and other
    /// GUI apps holding a port stay hidden until the user asks to see them.
    var showAllPorts: Bool {
        didSet { defaults.set(showAllPorts, forKey: Key.showAllPorts) }
    }

    var showPortCountInMenuBar: Bool {
        didSet { defaults.set(showPortCountInMenuBar, forKey: Key.showPortCountInMenuBar) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.refreshInterval: RefreshInterval.normal.rawValue,
            Key.confirmBeforeTerminating: true,
            Key.forceQuitUnresponsive: true,
            Key.openUsingHTTPS: false,
            Key.appearance: AppearancePreference.system.rawValue,
            Key.showAllPorts: false,
            Key.showPortCountInMenuBar: true,
        ])

        self.refreshInterval = RefreshInterval(rawValue: defaults.integer(forKey: Key.refreshInterval)) ?? .normal
        self.confirmBeforeTerminating = defaults.bool(forKey: Key.confirmBeforeTerminating)
        self.forceQuitUnresponsive = defaults.bool(forKey: Key.forceQuitUnresponsive)
        self.openUsingHTTPS = defaults.bool(forKey: Key.openUsingHTTPS)
        self.appearance = AppearancePreference(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .system
        self.showAllPorts = defaults.bool(forKey: Key.showAllPorts)
        self.showPortCountInMenuBar = defaults.bool(forKey: Key.showPortCountInMenuBar)
    }
}
