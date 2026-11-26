import Foundation
import SwiftData

/// A project and the set of services that make it up.
///
/// The schema is defined now so persistence is part of the foundation rather than something
/// bolted on later. Workspace editing and lifecycle control arrive in Phase 2.
@Model
final class Workspace {
    var name: String = ""
    /// Absolute path of the project directory.
    var directoryPath: String = ""
    var symbolName: String = "folder.fill"
    var toneRawValue: String = AccentTone.blue.rawValue
    var createdAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \WorkspaceService.workspace)
    var services: [WorkspaceService] = []

    init(
        name: String,
        directoryPath: String,
        symbolName: String = "folder.fill",
        tone: AccentTone = .blue,
        createdAt: Date = Date()
    ) {
        self.name = name
        self.directoryPath = directoryPath
        self.symbolName = symbolName
        self.toneRawValue = tone.rawValue
        self.createdAt = createdAt
    }

    var tone: AccentTone {
        get { AccentTone(rawValue: toneRawValue) ?? .blue }
        set { toneRawValue = newValue.rawValue }
    }

    /// Services in the order they should be started.
    var orderedServices: [WorkspaceService] {
        services.sorted { $0.startupOrder < $1.startupOrder }
    }
}

/// One process inside a workspace, for example a dev server or a database container.
@Model
final class WorkspaceService {
    var name: String = ""
    /// Command line exactly as it would be typed in a shell.
    var command: String = ""
    /// Working directory, relative paths resolved against the workspace directory.
    var workingDirectory: String = ""
    /// Names of the environment variables this service needs. Secret values are held in the
    /// Keychain under the service identifier, never in the database.
    var environmentKeys: [String] = []
    /// Plain, non secret environment values.
    var environmentValues: [String: String] = [:]
    var expectedPort: Int?
    var startupOrder: Int = 0
    /// Names of services inside the same workspace that must be healthy first.
    var dependencyNames: [String] = []
    /// Optional URL polled to decide whether the service came up.
    var healthCheckURL: String?

    var workspace: Workspace?

    init(
        name: String,
        command: String,
        workingDirectory: String = "",
        expectedPort: Int? = nil,
        startupOrder: Int = 0,
        dependencyNames: [String] = [],
        healthCheckURL: String? = nil
    ) {
        self.name = name
        self.command = command
        self.workingDirectory = workingDirectory
        self.expectedPort = expectedPort
        self.startupOrder = startupOrder
        self.dependencyNames = dependencyNames
        self.healthCheckURL = healthCheckURL
    }
}
