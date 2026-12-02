import Foundation

/// One container as `docker ps -a` reported it.
struct DockerContainer: Identifiable, Sendable, Hashable {
    enum State: String, Sendable, Hashable {
        case running
        case paused
        case restarting
        case created
        case exited
        case dead
        case removing

        /// Running, paused and restarting containers can be stopped; the rest can be started.
        var isUp: Bool {
            switch self {
            case .running, .paused, .restarting: true
            case .created, .exited, .dead, .removing: false
            }
        }

        var tone: AccentTone {
            switch self {
            case .running: .green
            case .paused, .restarting: .orange
            case .created: .blue
            case .exited, .removing: .gray
            case .dead: .red
            }
        }

        var title: String {
            switch self {
            case .running: "Running"
            case .paused: "Paused"
            case .restarting: "Restarting"
            case .created: "Created"
            case .exited: "Exited"
            case .dead: "Dead"
            case .removing: "Removing"
            }
        }
    }

    /// The full id, which is what every docker command is given.
    let id: String
    let name: String
    let image: String
    let state: State
    /// Docker's own wording, such as "Up 3 hours" or "Exited (0) 2 days ago".
    let statusText: String
    let ports: [DockerPortMapping]
    /// From the `com.docker.compose.*` labels, when Compose created the container.
    let composeProject: String?
    let composeService: String?
    /// Where `docker compose` ran, and the files it read, so the project can be brought up
    /// again exactly as it was. Empty for a container Compose did not make.
    var composeWorkingDirectory: String? = nil
    var composeConfigFiles: [String] = []

    var shortID: String { String(id.prefix(12)) }

    /// Host ports a browser can reach, once each, in order.
    var publishedPorts: [Int] {
        var seen = Set<Int>()
        return ports.compactMap(\.hostPort).filter { seen.insert($0).inserted }
    }
}

/// One entry of the `Ports` column: `0.0.0.0:5432->5432/tcp`, or `6379/tcp` when the port is
/// exposed but not published to the host.
struct DockerPortMapping: Sendable, Hashable {
    let hostIP: String?
    let hostPort: Int?
    let containerPort: Int
    let networkProtocol: String
}
