import Foundation

/// Sidebar sections. Each one names the phase that fills it in, so the interface is honest
/// about what is built rather than showing a feature that does nothing.
enum MainSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case workspaces
    case ports
    case processes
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
        case .processes: "Processes"
        case .docker: "Docker"
        case .homebrew: "Homebrew"
        case .logs: "Logs"
        case .settings: "Settings"
        }
    }

    var symbolName: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .workspaces: "folder"
        case .ports: "point.3.connected.trianglepath.dotted"
        case .processes: "list.bullet.rectangle"
        case .docker: "shippingbox"
        case .homebrew: "mug"
        case .logs: "text.alignleft"
        case .settings: "gearshape"
        }
    }

    /// Nil when the section is live today.
    var plannedPhase: Int? {
        switch self {
        case .overview, .ports, .processes, .settings: nil
        case .workspaces, .logs: 2
        case .docker, .homebrew: 3
        }
    }

    var plannedSummary: String {
        switch self {
        case .workspaces:
            "Group a project's services into one workspace and start, stop or restart the whole environment in one click, with startup order, dependencies and health checks."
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

    static var navigable: [MainSection] {
        allCases.filter { $0 != .settings }
    }
}
