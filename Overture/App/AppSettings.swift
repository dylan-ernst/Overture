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
        static let hideInactiveWorkspacesInPopover = "hideInactiveWorkspacesInPopover"
        static let disabledAlerts = "disabledAlerts"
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

    /// Development work is the point of Overture, so macOS daemons, sync agents and other
    /// GUI apps holding a port stay hidden until the user asks to see them.
    var showAllPorts: Bool {
        didSet { defaults.set(showAllPorts, forKey: Key.showAllPorts) }
    }

    var showPortCountInMenuBar: Bool {
        didSet { defaults.set(showPortCountInMenuBar, forKey: Key.showPortCountInMenuBar) }
    }

    /// Leaves workspaces with nothing running out of the popover, so it only lists what is up.
    var hideInactiveWorkspacesInPopover: Bool {
        didSet { defaults.set(hideInactiveWorkspacesInPopover, forKey: Key.hideInactiveWorkspacesInPopover) }
    }

    /// Alerts the user switched off. Stored as the ones turned off rather than on, so an
    /// alert added in a later version starts on.
    private(set) var disabledAlerts: Set<AlertKind> {
        didSet { defaults.set(disabledAlerts.map(\.rawValue).sorted(), forKey: Key.disabledAlerts) }
    }

    func isAlertEnabled(_ kind: AlertKind) -> Bool {
        !disabledAlerts.contains(kind)
    }

    func setAlert(_ kind: AlertKind, enabled: Bool) {
        if enabled {
            disabledAlerts.remove(kind)
        } else {
            disabledAlerts.insert(kind)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.refreshInterval: Default.refreshInterval.rawValue,
            Key.confirmBeforeTerminating: Default.confirmBeforeTerminating,
            Key.forceQuitUnresponsive: Default.forceQuitUnresponsive,
            Key.openUsingHTTPS: Default.openUsingHTTPS,
            Key.appearance: Default.appearance.rawValue,
            Key.showAllPorts: Default.showAllPorts,
            Key.showPortCountInMenuBar: Default.showPortCountInMenuBar,
            Key.hideInactiveWorkspacesInPopover: Default.hideInactiveWorkspacesInPopover,
        ])

        self.refreshInterval = RefreshInterval(rawValue: defaults.integer(forKey: Key.refreshInterval))
            ?? Default.refreshInterval
        self.confirmBeforeTerminating = defaults.bool(forKey: Key.confirmBeforeTerminating)
        self.forceQuitUnresponsive = defaults.bool(forKey: Key.forceQuitUnresponsive)
        self.openUsingHTTPS = defaults.bool(forKey: Key.openUsingHTTPS)
        self.appearance = AppearancePreference(rawValue: defaults.string(forKey: Key.appearance) ?? "")
            ?? Default.appearance
        self.showAllPorts = defaults.bool(forKey: Key.showAllPorts)
        self.showPortCountInMenuBar = defaults.bool(forKey: Key.showPortCountInMenuBar)
        self.hideInactiveWorkspacesInPopover = defaults.bool(forKey: Key.hideInactiveWorkspacesInPopover)
        // Names this version does not know are dropped rather than failing the whole set.
        let storedAlerts = defaults.stringArray(forKey: Key.disabledAlerts) ?? []
        self.disabledAlerts = Set(storedAlerts.compactMap(AlertKind.init(rawValue:)))
    }

    /// True when nothing has been changed from what Overture ships with, so the settings
    /// screen can leave its reset control switched off rather than offering a no op.
    var isUsingDefaults: Bool {
        refreshInterval == Default.refreshInterval
            && confirmBeforeTerminating == Default.confirmBeforeTerminating
            && forceQuitUnresponsive == Default.forceQuitUnresponsive
            && openUsingHTTPS == Default.openUsingHTTPS
            && appearance == Default.appearance
            && showAllPorts == Default.showAllPorts
            && showPortCountInMenuBar == Default.showPortCountInMenuBar
            && hideInactiveWorkspacesInPopover == Default.hideInactiveWorkspacesInPopover
            && disabledAlerts == Default.disabledAlerts
    }

    /// Puts every preference back to what Overture ships with.
    ///
    /// Each assignment goes through its own setter, so the change is written to disk the
    /// same way a click would write it and a later launch reads the defaults back.
    func resetToDefaults() {
        refreshInterval = Default.refreshInterval
        confirmBeforeTerminating = Default.confirmBeforeTerminating
        forceQuitUnresponsive = Default.forceQuitUnresponsive
        openUsingHTTPS = Default.openUsingHTTPS
        appearance = Default.appearance
        showAllPorts = Default.showAllPorts
        showPortCountInMenuBar = Default.showPortCountInMenuBar
        hideInactiveWorkspacesInPopover = Default.hideInactiveWorkspacesInPopover
        disabledAlerts = Default.disabledAlerts
    }
}

/// What the app ships with, in one place so registering the defaults and resetting to them
/// cannot drift apart.
private enum Default {
    static let refreshInterval = RefreshInterval.normal
    static let confirmBeforeTerminating = true
    static let forceQuitUnresponsive = true
    static let openUsingHTTPS = false
    static let appearance = AppearancePreference.system
    static let showAllPorts = false
    static let showPortCountInMenuBar = true
    static let hideInactiveWorkspacesInPopover = false
    static let disabledAlerts: Set<AlertKind> = []
}
