import Foundation

/// Sidebar sections. Each one names the phase that fills it in, so the interface is honest
/// about what is built rather than showing a feature that does nothing.
enum MainSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case workspaces
    case ports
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
        case .docker: "Containers and Compose projects"
        case .homebrew: "Homebrew services on this Mac"
        case .logs: "Activity, events, and service changes"
        case .settings: "Scanning, stopping, menu bar and appearance"
        }
    }

    /// Nil when the section is live today.
    var plannedPhase: Int? {
        switch self {
        case .overview, .workspaces, .ports, .settings: nil
        case .logs: 2
        case .docker, .homebrew: 3
        }
    }

    var plannedSummary: String {
        switch self {
        case .logs:
            "Live output from every process Overture starts, with standard output and errors separated, search, and a retention limit."
        case .docker:
            "Containers and Compose projects: start, stop, restart, mapped ports, resource usage and live logs."
        case .homebrew:
            "Every Homebrew service on the machine, running or stopped, on both Apple Silicon and Intel install paths."
        default:
            ""
        }
    }
}
