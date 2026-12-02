import Foundation

/// A Compose project, put together from the labels Compose leaves on its containers. There
/// is no Compose file reading here: the containers say which project, folder and files they
/// came from, and that is what `docker compose` is given back.
struct DockerComposeProject: Identifiable, Sendable, Hashable {
    let name: String
    let workingDirectory: String?
    let configFiles: [String]
    let containers: [DockerContainer]

    var id: String { name }

    var runningCount: Int { containers.filter(\.state.isUp).count }

    /// Splits containers into Compose projects, by name, and the containers no project owns.
    /// Order inside each keeps the order given, so the caller's sort holds.
    static func group(_ containers: [DockerContainer]) -> (projects: [DockerComposeProject], standalone: [DockerContainer]) {
        var byProject: [String: [DockerContainer]] = [:]
        var standalone: [DockerContainer] = []
        for container in containers {
            if let project = container.composeProject, !project.isEmpty {
                byProject[project, default: []].append(container)
            } else {
                standalone.append(container)
            }
        }

        let projects = byProject.map { (name: String, members: [DockerContainer]) -> DockerComposeProject in
            // Every container of a project carries the same folder and files; take the first
            // that has them, in case one was made by an older Compose without the labels.
            let source = members.first { !$0.composeConfigFiles.isEmpty } ?? members[0]
            return DockerComposeProject(
                name: name,
                workingDirectory: source.composeWorkingDirectory,
                configFiles: source.composeConfigFiles,
                containers: members
            )
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        return (projects, standalone)
    }
}

/// One container's resource use from `docker stats --no-stream`.
struct DockerStats: Sendable, Hashable {
    /// Of one core, so a busy container on four cores can read up to 400%.
    let cpuPercent: Double
    let memoryBytes: UInt64
    let memoryLimitBytes: UInt64
}
