import Foundation
import Observation
import SwiftData

/// Composition root. Every concrete system integration is chosen here and nowhere else,
/// so the rest of the app depends on protocols and can be driven by fakes in tests.
@MainActor
@Observable
final class AppEnvironment {
    let settings: AppSettings
    let activity: ActivityLog
    let coordinator: ScanCoordinator
    let actions: ServiceActions
    let modelContainer: ModelContainer
    let workspaces: WorkspaceStore

    init(
        settings: AppSettings,
        activity: ActivityLog,
        coordinator: ScanCoordinator,
        actions: ServiceActions,
        modelContainer: ModelContainer
    ) {
        self.settings = settings
        self.activity = activity
        self.coordinator = coordinator
        self.actions = actions
        self.modelContainer = modelContainer
        // On the container's main context, which is the one the window's `@Query` reads.
        self.workspaces = WorkspaceStore(
            context: modelContainer.mainContext,
            secrets: KeychainSecretStore(),
            activity: activity
        )
    }

    /// Begins the refresh loop. Called once at launch rather than from a view, because the
    /// dropdown's content is built lazily and the menu bar count must be right before the
    /// first time it is opened.
    func start() {
        coordinator.start()
    }

    static func live() -> AppEnvironment {
        let settings = AppSettings()
        let activity = ActivityLog()

        let runner = SystemCommandRunner()
        let scanner = SystemScanner(
            portScanner: LsofPortScanner(runner: runner),
            processInspector: PSProcessInspector(runner: runner),
            detector: FrameworkDetector(),
            directoryReader: LsofWorkingDirectoryReader(runner: runner),
            projectResolver: ProjectResolver()
        )

        let coordinator = ScanCoordinator(scanner: scanner, settings: settings, activity: activity)
        let actions = ServiceActions(
            controller: SignalProcessController(),
            portScanner: LsofPortScanner(runner: runner),
            settings: settings,
            activity: activity
        )

        return AppEnvironment(
            settings: settings,
            activity: activity,
            coordinator: coordinator,
            actions: actions,
            modelContainer: Self.makeModelContainer(activity: activity)
        )
    }

    /// Workspaces are user data, so a failure to open the store must never crash the app.
    /// Falling back to memory keeps Overture usable and says so in the activity list.
    private static func makeModelContainer(activity: ActivityLog) -> ModelContainer {
        let schema = Schema([Workspace.self, WorkspaceService.self])

        do {
            return try ModelContainer(for: schema)
        } catch {
            activity.record(.failure, "Workspace storage could not be opened, so this session will not be saved.")
            do {
                return try ModelContainer(
                    for: schema,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)
                )
            } catch {
                fatalError("SwiftData could not start even in memory: \(error)")
            }
        }
    }
}
