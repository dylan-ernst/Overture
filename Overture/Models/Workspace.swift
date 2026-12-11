import Foundation
import SwiftData

/// A project and the set of services that make it up.
///
/// Created and edited on the Workspaces screen. Starting and stopping its services is the
/// rest of phase 2.
@Model
final class Workspace {
    var name: String = ""
    /// Absolute path of the project directory.
    var directoryPath: String = ""
    var symbolName: String = "folder.fill"
    /// False means the project's favicon is shown when it has one, so a workspace wears its
    /// site's icon by default. True once the user picks a symbol instead.
    var prefersSymbol: Bool = false
    var toneRawValue: String = AccentTone.blue.rawValue
    var createdAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \WorkspaceService.workspace)
    var services: [WorkspaceService] = []

    init(
        name: String,
        directoryPath: String,
        symbolName: String = "folder.fill",
        prefersSymbol: Bool = false,
        tone: AccentTone = .blue,
        createdAt: Date = Date()
    ) {
        self.name = name
        self.directoryPath = directoryPath
        self.symbolName = symbolName
        self.prefersSymbol = prefersSymbol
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
    /// Stable identity, so a dependency survives the service it points at being renamed.
    /// Also the Keychain account secret values are stored under.
    var serviceID: UUID = UUID()
    var name: String = ""
    /// Command line exactly as it would be typed in Terminal. It runs through the user's
    /// login shell, the one place Overture uses a shell, because `npm run dev` needs the
    /// `PATH` that nvm and Homebrew set up there. The text is the user's own and is never
    /// built from scanned data.
    var command: String = ""
    /// Working directory as typed. Empty means the workspace folder, and a relative path is
    /// resolved against it.
    var workingDirectory: String = ""
    /// Names of the secret environment variables. Their values live in the Keychain under
    /// `serviceID`, never in the database.
    var secretEnvironmentKeys: [String] = []
    /// Plain, non secret environment variables, name to value.
    var environmentValues: [String: String] = [:]
    var expectedPort: Int?
    var startupOrder: Int = 0
    /// `serviceID`s of services in the same workspace that must be ready first: the expected
    /// port is listening and, when there is one, the health check URL answers.
    var dependencyIDs: [UUID] = []
    /// Optional loopback URL polled while the service runs and before anything that needs it
    /// starts. Without one, the expected port is the health check.
    var healthCheckURL: String?

    var workspace: Workspace?

    init(
        name: String,
        command: String,
        workingDirectory: String = "",
        expectedPort: Int? = nil,
        startupOrder: Int = 0,
        dependencyIDs: [UUID] = [],
        healthCheckURL: String? = nil
    ) {
        self.name = name
        self.command = command
        self.workingDirectory = workingDirectory
        self.expectedPort = expectedPort
        self.startupOrder = startupOrder
        self.dependencyIDs = dependencyIDs
        self.healthCheckURL = healthCheckURL
    }
}
