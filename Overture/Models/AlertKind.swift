import Foundation

/// Activity worth interrupting the user for with a macOS notification. Set by the code that
/// records the event, never guessed from its wording, and each can be switched off in Settings.
enum AlertKind: String, CaseIterable, Identifiable, Sendable {
    case serviceCrashed
    case healthCheckFailed
    case portConflict
    case workspaceStarted
    case memoryPressure

    var id: String { rawValue }

    /// The notification's title. The body is the activity message itself.
    var title: String {
        switch self {
        case .serviceCrashed: "Service crashed"
        case .healthCheckFailed: "Health check failed"
        case .portConflict: "Port conflict"
        case .workspaceStarted: "Workspace started"
        case .memoryPressure: "Memory is running low"
        }
    }

    /// The switch in Settings.
    var settingName: String {
        switch self {
        case .serviceCrashed: "A service crashes"
        case .healthCheckFailed: "A health check fails"
        case .portConflict: "Two processes claim one port"
        case .workspaceStarted: "A whole workspace finishes starting"
        case .memoryPressure: "This Mac comes under memory pressure"
        }
    }
}
