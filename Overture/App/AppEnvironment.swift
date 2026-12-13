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
    let runner: ServiceRunner
    let lifecycle: WorkspaceLifecycle
    let health: HealthMonitor
    let docker: DockerControlling
    /// Shared by the Docker screen and the sidebar count, so both read one poll.
    let dockerModel: DockerViewModel
    /// Shared by the Homebrew screen and the sidebar count, so both read one poll.
    let homebrewModel: HomebrewViewModel
    let launchAtLogin: LaunchAtLogin
    let alerts: AlertNotifier
    /// The whole machine's CPU and memory, for the popover's usage bars.
    let systemUsage: SystemUsageMonitor

    /// Where the popover's header buttons asked the main window to go. The window takes
    /// it and clears it, whether it was already open or is opening because of the request.
    var requestedSection: MainSection?
    /// Set with `requestedSection = .workspaces` to open the new workspace sheet there.
    var requestsNewWorkspace = false

    init(
        settings: AppSettings,
        activity: ActivityLog,
        coordinator: ScanCoordinator,
        actions: ServiceActions,
        modelContainer: ModelContainer,
        docker: DockerControlling = DockerCLIClient(runner: SystemCommandRunner(), locator: DockerLocator()),
        homebrew: HomebrewControlling = HomebrewCLIClient(runner: SystemCommandRunner(), locator: HomebrewLocator()),
        loginItem: LoginItemControlling = MainAppLoginItem(),
        notifier: UserNotifying = SystemUserNotifier(),
        statsReader: SystemStatsReading = MachSystemStatsReader()
    ) {
        self.docker = docker
        self.dockerModel = DockerViewModel(client: docker, activity: activity)
        self.homebrewModel = HomebrewViewModel(client: homebrew, activity: activity)
        self.settings = settings
        self.activity = activity
        self.coordinator = coordinator
        self.actions = actions
        self.modelContainer = modelContainer
        self.launchAtLogin = LaunchAtLogin(item: loginItem, activity: activity)
        self.alerts = AlertNotifier(notifier: notifier, settings: settings, activity: activity)
        self.systemUsage = SystemUsageMonitor(reader: statsReader, coordinator: coordinator, activity: activity)
        let secrets = KeychainSecretStore()
        // On the container's main context, which is the one the window's `@Query` reads.
        let store = WorkspaceStore(
            context: modelContainer.mainContext,
            secrets: secrets,
            activity: activity
        )
        self.workspaces = store
        // Every port in the latest scan counts, not only the visible ones: a hidden process
        // holding the port would still make the service fail to bind.
        let runner = ServiceRunner(
            launcher: SpawnServiceLauncher(),
            secrets: secrets,
            settings: settings,
            activity: activity,
            portOwner: { [coordinator] port in
                coordinator.snapshot.services
                    .first { $0.port == port }
                    .map { "\($0.displayName), pid \($0.pid)" }
            }
        )
        self.runner = runner
        // A fresh lsof per check rather than the last scan, which can be seconds behind a
        // dependency that has just opened its port. A failed scan reads as not listening,
        // which ends in the bounded timeout rather than a false "ready".
        let portScanner = LsofPortScanner(runner: SystemCommandRunner())
        let prober = HealthProber()
        self.lifecycle = WorkspaceLifecycle(
            runner: runner,
            activity: activity,
            isListening: { port in
                guard let ports = try? await portScanner.listeningPorts() else { return false }
                return ports.contains { $0.port == port }
            },
            isHealthy: { check in await prober.probe(check).isHealthy }
        )
        self.health = HealthMonitor(
            runner: runner,
            prober: prober,
            activity: activity,
            services: { try store.workspaces().flatMap(\.services) }
        )
    }

    /// Begins the refresh loop. Called once at launch rather than from a view, because the
    /// dropdown's content is built lazily and the menu bar count must be right before the
    /// first time it is opened.
    func start() {
        // First, so an alert raised by the first scan is not missed.
        alerts.start()
        coordinator.start()
        health.start()
        systemUsage.start()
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
            activity.record(.failure, "Workspace storage could not be opened, so this session will not be saved.", about: .system)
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
