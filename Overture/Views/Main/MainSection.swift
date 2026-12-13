import Foundation

/// Sidebar sections. Each one names the phase that fills it in, so the interface is honest
/// about what is built rather than showing a feature that does nothing.
enum MainSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case workspaces
    case ports
    case resources
    case docker
    case homebrew
    case logs
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .workspaces: "Workspaces"
        case .ports: "Ports"
        case .resources: "CPU & Memory"
        case .docker: "Docker"
        case .homebrew: "Homebrew"
        case .logs: "Logs"
        case .settings: "Settings"
        }
    }

    var symbolName: String {
        switch self {
        case .overview: "house"
        case .workspaces: "square.3.layers.3d"
        case .ports: "point.3.connected.trianglepath.dotted"
        case .resources: "cpu"
        case .docker: "shippingbox"
        case .homebrew: "mug"
        case .logs: "apple.terminal"
        case .settings: "gearshape"
        }
    }

    /// The line under the title in the section header. Workspaces replaces it with a live
    /// count, since that says more than a description.
    var subtitle: String {
        switch self {
        case .overview: "Services, resources and recent activity"
        case .workspaces: "Projects and the services they run"
        case .ports: "Every listening port and the process behind it"
        case .resources: "Every process, and how much of this Mac it is using"
        case .docker: "Containers and Compose projects"
        case .homebrew: "Homebrew services on this Mac"
        case .logs: "Activity, events, and service changes"
        case .settings: "Scanning, stopping, menu bar and appearance"
        }
    }

    /// Nil when the section is live today, which every section now is. Kept so a section
    /// added before it is built can say so through `PlannedSectionView`.
    var plannedPhase: Int? { nil }

    var plannedSummary: String { "" }
}
