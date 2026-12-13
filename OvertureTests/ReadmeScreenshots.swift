import AppKit
import SwiftData
import SwiftUI
import XCTest
@testable import Overture

/// Renders the README's images from the real views, fed a made-up machine: demo dev
/// servers, one demo workspace, Docker, Homebrew and usage figures. Nothing from the Mac
/// running it appears, so no real project names or paths end up in a public README.
///
/// Skipped unless asked for: `make screenshots`. Writes to `assets/readme/`.
@MainActor
final class ReadmeScreenshots: XCTestCase {
    private static let outputDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("assets/readme", isDirectory: true)

    func testRenderReadmeImages() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OVERTURE_SCREENSHOTS"] == "1", "Run with make screenshots")
        try FileManager.default.createDirectory(at: Self.outputDirectory, withIntermediateDirectories: true)

        let created = try Demo.createProjectFolders()
        let foldKey = "workspaces.expandedFolders"
        let savedFolds = UserDefaults.standard.object(forKey: foldKey)
        UserDefaults.standard.set(["storefront", "billing"].map { "\(Demo.root)/\($0)" }.joined(separator: "\n"), forKey: foldKey)
        defer {
            UserDefaults.standard.set(savedFolds, forKey: foldKey)
            Demo.remove(created)
        }

        let environment = try await Demo.environment()
        let windowSize = CGSize(width: 1_120, height: 720)

        let popover = try render(popoverView(environment), size: nil, name: "popover")
        var shots: [MainSection: NSImage] = [:]
        for section in [MainSection.overview, .workspaces, .resources, .docker, .logs] {
            shots[section] = try render(windowView(environment, section: section), size: windowSize, name: "window-\(section.rawValue)")
        }

        let overview = try XCTUnwrap(shots[.overview])
        _ = try render(Hero(window: overview, popover: popover), size: CGSize(width: 1_600, height: 900), name: "hero")
    }

    // MARK: Views

    private func popoverView(_ environment: AppEnvironment) -> some View {
        MenuBarContentView(environment: environment, willOpenMainWindow: {})
            .modelContainer(environment.modelContainer)
            .fixedSize(horizontal: false, vertical: true)
            .background(PopoverBackdrop())
    }

    private func windowView(_ environment: AppEnvironment, section: MainSection) -> some View {
        environment.requestedSection = section
        return MainWindowView(environment: environment)
            .modelContainer(environment.modelContainer)
    }

    // MARK: Rendering

    /// Hosts the view in a dark borderless window, lets it settle, and writes a 2x PNG.
    /// A nil size takes the view's own fitting size.
    @discardableResult
    private func render<V: View>(_ view: V, size: CGSize?, name: String) throws -> NSImage {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        let frameSize = size ?? host.fittingSize
        host.frame = CGRect(origin: .zero, size: frameSize)

        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .windowBackgroundColor
        window.contentView = host
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))

        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(frameSize.width * 2),
            pixelsHigh: Int(frameSize.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        rep.size = frameSize
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: Self.outputDirectory.appendingPathComponent("\(name).png"))

        window.contentView = nil
        window.close()

        let image = NSImage(size: frameSize)
        image.addRepresentation(rep)
        return image
    }
}

/// The popover's material, which an offscreen render does not draw on its own.
private struct PopoverBackdrop: View {
    var body: some View {
        Color(red: 0.16, green: 0.16, blue: 0.18)
    }
}

// MARK: Hero

/// The README's banner: the name and what it does on the left, the real main window with
/// the real popover in front of it on the right.
private struct Hero: View {
    let window: NSImage
    let popover: NSImage

    private let lavender = Color(red: 0.80, green: 0.67, blue: 1.00)

    var body: some View {
        ZStack {
            background
            HStack(alignment: .center, spacing: 40) {
                pitch
                    .frame(width: 480, alignment: .leading)
                screens
            }
            .padding(.horizontal, 64)
        }
        .frame(width: 1_600, height: 900)
    }

    private var background: some View {
        ZStack {
            Color(red: 0.055, green: 0.055, blue: 0.075)
            RadialGradient(colors: [lavender.opacity(0.22), .clear], center: .init(x: 0.72, y: 0.35), startRadius: 0, endRadius: 760)
            RadialGradient(colors: [Color.blue.opacity(0.10), .clear], center: .init(x: 0.1, y: 0.95), startRadius: 0, endRadius: 600)
        }
    }

    private var pitch: some View {
        VStack(alignment: .leading, spacing: 26) {
            Image("SidebarWordmark")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.white)
                .frame(height: 92, alignment: .leading)

            Text("Your entire development environment, one click away.")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)

            Text("Every dev server, port, workspace, container and Homebrew service on your Mac, in one native menu bar app.")
                .font(.system(size: 19))
                .foregroundStyle(.white.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 13) {
                point("point.3.connected.trianglepath.dotted", "Every listening port, named after its project")
                point("square.3.layers.3d", "Start a whole workspace in dependency order")
                point("cpu", "See exactly what is using your CPU and memory")
                point("shippingbox", "Docker, Compose and Homebrew in the same place")
                point("lock.shield", "Local only. Never root. No telemetry.")
            }
            .padding(.top, 6)
        }
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(lavender)
                .frame(width: 24)
            Text(text)
                .font(.system(size: 16.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.86))
        }
    }

    /// The window fills the right of the banner; the popover overlaps its lower left, as
    /// it would drop from the menu bar over an open window.
    private var screens: some View {
        let windowWidth: CGFloat = 860
        let windowHeight = windowWidth * window.size.height / window.size.width
        let popoverWidth: CGFloat = 300
        let popoverHeight = popoverWidth * popover.size.height / popover.size.width

        return ZStack(alignment: .topLeading) {
            framed(window, width: windowWidth, height: windowHeight, opacity: 0.14)
                .offset(x: 80, y: 0)
            framed(popover, width: popoverWidth, height: popoverHeight, opacity: 0.2)
                .offset(x: 0, y: max(0, 780 - popoverHeight))
        }
        .frame(width: 940, height: 780, alignment: .topLeading)
    }

    private func framed(_ image: NSImage, width: CGFloat, height: CGFloat, opacity: Double) -> some View {
        Image(nsImage: image)
            .resizable()
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(opacity), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.6), radius: 36, y: 18)
    }
}

// MARK: Demo machine

private enum Demo {
    /// Under the real home folder, because the interface shortens it to `~`, so the
    /// images read `~/Code/storefront` and never show whose Mac rendered them.
    static let root = NSHomeDirectory() + "/Code"
    static let projectNames = ["storefront", "design-system", "billing", "analytics"]

    struct Server {
        let pid: Int32
        let port: Int
        let project: String?
        let path: String
        let command: String
        let cpu: Double
        let megabytes: UInt64
        let uptime: TimeInterval
    }

    static let servers: [Server] = [
        Server(pid: 5421, port: 3000, project: "storefront", path: "/opt/homebrew/bin/node",
               command: "node node_modules/.bin/next dev", cpu: 6.2, megabytes: 412, uptime: 2 * 86_400 + 14 * 3_600),
        Server(pid: 5502, port: 4000, project: "storefront", path: "/opt/homebrew/bin/node",
               command: "node api/server.js", cpu: 1.4, megabytes: 96, uptime: 2 * 86_400 + 14 * 3_600),
        Server(pid: 6128, port: 5173, project: "design-system", path: "/opt/homebrew/bin/node",
               command: "node node_modules/.bin/vite", cpu: 2.1, megabytes: 188, uptime: 31 * 3_600),
        Server(pid: 7221, port: 8000, project: "billing", path: "/opt/homebrew/bin/python3.12",
               command: "python3 manage.py runserver", cpu: 0.6, megabytes: 74, uptime: 3 * 3_600),
        Server(pid: 2234, port: 5432, project: nil, path: "/opt/homebrew/opt/postgresql@16/bin/postgres",
               command: "/opt/homebrew/opt/postgresql@16/bin/postgres -D /opt/homebrew/var/postgresql@16", cpu: 0.2, megabytes: 230, uptime: 19 * 86_400),
        Server(pid: 3331, port: 6379, project: nil, path: "/opt/homebrew/opt/redis/bin/redis-server",
               command: "/opt/homebrew/opt/redis/bin/redis-server 127.0.0.1:6379", cpu: 0.3, megabytes: 18, uptime: 19 * 86_400),
    ]

    /// The demo projects' folders, made only where nothing exists yet, so a workspace's
    /// folder is found. Returns what it made, deepest first, for `remove`.
    static func createProjectFolders() throws -> [URL] {
        var created: [URL] = []
        let rootURL = URL(fileURLWithPath: root, isDirectory: true)
        if !FileManager.default.fileExists(atPath: root) {
            try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: false)
            created.append(rootURL)
        }
        for name in projectNames {
            let folder = rootURL.appendingPathComponent(name, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: folder.path) else { continue }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            created.append(folder)
        }
        return created.reversed()
    }

    /// Removes only folders this run made, and only while they are still empty.
    static func remove(_ folders: [URL]) {
        for folder in folders {
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            if contents.isEmpty { try? FileManager.default.removeItem(at: folder) }
        }
    }

    @MainActor
    static func environment() async throws -> AppEnvironment {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "OvertureReadme-\(UUID().uuidString)"))
        let settings = AppSettings(defaults: defaults)
        let activity = ActivityLog()
        let scanner = SystemScanner(
            portScanner: Ports(),
            processInspector: Processes(),
            detector: FrameworkDetector(),
            directoryReader: Directories(),
            projectResolver: Projects()
        )
        let coordinator = ScanCoordinator(scanner: scanner, settings: settings, activity: activity, currentUser: "dev")
        let actions = ServiceActions(controller: SignalProcessController(), portScanner: Ports(), settings: settings, activity: activity)
        let container = try ModelContainer(
            for: Schema([Workspace.self, WorkspaceService.self]),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        addWorkspaces(to: container.mainContext)

        let environment = AppEnvironment(
            settings: settings,
            activity: activity,
            coordinator: coordinator,
            actions: actions,
            modelContainer: container,
            docker: Docker(),
            homebrew: Homebrew(),
            loginItem: LoginItem(),
            notifier: Notifier(),
            statsReader: Stats()
        )

        await coordinator.refresh()
        environment.systemUsage.sample()
        environment.systemUsage.sample()
        await environment.dockerModel.refresh()
        await environment.homebrewModel.refresh()
        seedActivity(activity)
        return environment
    }

    @MainActor
    private static func addWorkspaces(to context: ModelContext) {
        let storefront = Workspace(name: "Storefront", directoryPath: "\(root)/storefront", symbolName: "cart.fill", prefersSymbol: true, tone: .purple)
        let api = WorkspaceService(name: "API", command: "npm run api", expectedPort: 4000,
                                   startupOrder: 1)
        let web = WorkspaceService(name: "Web", command: "npm run dev", expectedPort: 3000,
                                   startupOrder: 2, dependencyIDs: [api.serviceID], healthCheckURL: "http://localhost:3000")
        context.insert(storefront)
        for service in [api, web] {
            context.insert(service)
            service.workspace = storefront
        }

        let billing = Workspace(name: "Billing", directoryPath: "\(root)/billing", symbolName: "creditcard.fill", prefersSymbol: true, tone: .green)
        let django = WorkspaceService(name: "Django", command: "python3 manage.py runserver", expectedPort: 8000)
        context.insert(billing)
        context.insert(django)
        django.workspace = billing
        try? context.save()
    }

    @MainActor
    private static func seedActivity(_ activity: ActivityLog) {
        activity.clear()
        let now = Date()
        let events: [(TimeInterval, ActivityEvent.Kind, String, ActivitySubject)] = [
            (3_400, .success, "Started the Storefront workspace.", .workspace),
            (2_900, .success, "Vite started listening on port 5173.", .port(5173)),
            (1_800, .warning, "Port 8080 is held by Docker and Control Center.", .port(8080)),
            (1_200, .info, "Container mailpit was stopped.", .system),
            (600, .failure, "Billing exited with code 1. Last output: ModuleNotFoundError: No module named 'stripe'", .service(nil)),
            (240, .success, "Started Billing, pid 7221.", .service(nil)),
            (45, .info, "Overture will open at login.", .system),
        ]
        for (ago, kind, message, subject) in events {
            activity.record(kind, message, about: subject, at: now.addingTimeInterval(-ago))
        }
    }

    // MARK: Fakes

    struct Ports: PortScanning {
        func listeningPorts() async throws -> [ListeningPort] {
            servers.map { ListeningPort(port: $0.port, address: "127.0.0.1", networkProtocol: .tcp, pid: $0.pid, processName: "node") }
        }
    }

    struct Processes: ProcessInspecting {
        func runningProcesses() async throws -> [Int32: SystemProcess] {
            var processes: [Int32: SystemProcess] = [:]
            for server in servers {
                processes[server.pid] = SystemProcess(
                    pid: server.pid, parentPID: 1, user: "dev", cpuPercent: server.cpu,
                    residentMemoryBytes: server.megabytes << 20, uptime: server.uptime,
                    executablePath: server.path, commandLine: server.command, processGroup: server.pid
                )
            }
            let others: [(Int32, String, String, Double, UInt64)] = [
                (395, "_windowserver", "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", 3.6, 96),
                (812, "dev", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", 4.8, 640),
                (913, "dev", "/Applications/Visual Studio Code.app/Contents/MacOS/Electron", 3.1, 520),
                (1002, "dev", "/Applications/Slack.app/Contents/MacOS/Slack", 1.2, 310),
                (497, "root", "/usr/libexec/syspolicyd", 0.8, 28),
                (574, "root", "/System/Library/Frameworks/CoreServices.framework/Frameworks/Metadata.framework/Support/mds_stores", 1.6, 140),
                (1210, "dev", "/Applications/Docker.app/Contents/MacOS/com.docker.backend", 2.4, 380),
                (1311, "dev", "/Applications/Spotify.app/Contents/MacOS/Spotify", 0.9, 260),
            ]
            for (pid, user, path, cpu, megabytes) in others {
                processes[pid] = SystemProcess(pid: pid, parentPID: 1, user: user, cpuPercent: cpu,
                                               residentMemoryBytes: megabytes << 20, uptime: 86_400,
                                               executablePath: path, commandLine: path, processGroup: pid)
            }
            return processes
        }
    }

    struct Directories: WorkingDirectoryReading {
        func workingDirectories(for pids: [Int32]) async throws -> [Int32: String] {
            var directories: [Int32: String] = [:]
            for server in servers where pids.contains(server.pid) {
                directories[server.pid] = server.project.map { "\(root)/\($0)" } ?? "/"
            }
            return directories
        }
    }

    struct Projects: ProjectResolving {
        func resolve(workingDirectory: String) -> ProjectLocation? {
            guard workingDirectory.hasPrefix(root + "/") else { return nil }
            return ProjectLocation(root: workingDirectory, workingDirectory: workingDirectory, marker: "package.json")
        }
    }

    final class Stats: SystemStatsReading, @unchecked Sendable {
        private var calls: UInt32 = 0
        let coreCount = 10

        func memory() throws -> MemoryReading {
            let gib: UInt64 = 1 << 30
            return MemoryReading(total: 32 * gib, app: 11 * gib, wired: 3 * gib, compressed: 2 * gib, cached: 9 * gib)
        }

        func cpuTicks() throws -> CPUTicks {
            calls += 1
            return CPUTicks(user: calls * 240, system: calls * 90, idle: calls * 670, nice: 0)
        }

        func memoryPressure() -> MemoryPressure? { .normal }
    }

    struct Docker: DockerControlling {
        private static let containers: [DockerContainer] = [
            DockerContainer(id: "a1b2c3d4e5f6a1b2", name: "analytics-clickhouse-1", image: "clickhouse/clickhouse-server:24.8", state: .running,
                            statusText: "Up 3 hours", ports: [DockerPortMapping(hostIP: "0.0.0.0", hostPort: 8123, containerPort: 8123, networkProtocol: "tcp")],
                            composeProject: "analytics", composeService: "clickhouse",
                            composeWorkingDirectory: root + "/analytics", composeConfigFiles: [root + "/analytics/compose.yaml"]),
            DockerContainer(id: "b2c3d4e5f6a1b2c3", name: "analytics-grafana-1", image: "grafana/grafana:11.2", state: .running,
                            statusText: "Up 3 hours", ports: [DockerPortMapping(hostIP: "0.0.0.0", hostPort: 3001, containerPort: 3000, networkProtocol: "tcp")],
                            composeProject: "analytics", composeService: "grafana",
                            composeWorkingDirectory: root + "/analytics", composeConfigFiles: [root + "/analytics/compose.yaml"]),
            DockerContainer(id: "c3d4e5f6a1b2c3d4", name: "mailpit", image: "axllent/mailpit:latest", state: .exited,
                            statusText: "Exited (0) 20 minutes ago", ports: [], composeProject: nil, composeService: nil),
            DockerContainer(id: "d4e5f6a1b2c3d4e5", name: "minio", image: "minio/minio:latest", state: .running,
                            statusText: "Up 2 days", ports: [DockerPortMapping(hostIP: "0.0.0.0", hostPort: 9000, containerPort: 9000, networkProtocol: "tcp")],
                            composeProject: nil, composeService: nil),
        ]

        func status() async -> DockerStatus { .running(serverVersion: "27.3.1") }
        func containers() async throws -> [DockerContainer] { Self.containers }
        func perform(_ action: DockerContainerAction, on containerID: String) async throws {}
        func logs(of containerID: String, lines: Int) async throws -> [DockerLogLine] { [] }
        func stats() async throws -> [String: DockerStats] {
            [
                "a1b2c3d4e5f6a1b2": DockerStats(cpuPercent: 3.4, memoryBytes: 690 << 20, memoryLimitBytes: 8 << 30),
                "b2c3d4e5f6a1b2c3": DockerStats(cpuPercent: 0.7, memoryBytes: 120 << 20, memoryLimitBytes: 8 << 30),
                "d4e5f6a1b2c3d4e5": DockerStats(cpuPercent: 0.2, memoryBytes: 96 << 20, memoryLimitBytes: 8 << 30),
            ]
        }
        func compose(_ action: DockerComposeAction, project: DockerComposeProject) async throws {}
    }

    struct Homebrew: HomebrewControlling {
        func listing() async -> HomebrewListing {
            let prefix = "/opt/homebrew"
            func service(_ name: String, _ status: HomebrewService.Status, pid: Int32?) -> HomebrewService {
                HomebrewService(name: name, prefix: prefix, status: status, isRunning: pid != nil, pid: pid, exitCode: nil,
                                user: "dev", plistPath: nil, command: "\(prefix)/opt/\(name)/bin/\(name)", logPath: nil, errorLogPath: nil)
            }
            return HomebrewListing(
                installations: [HomebrewInstallation(prefix: prefix)],
                services: [service("postgresql@16", .started, pid: 2234), service("redis", .started, pid: 3331), service("nginx", .stopped, pid: nil)],
                failures: [:]
            )
        }

        func perform(_ action: HomebrewServiceAction, on service: HomebrewService) async throws {}
    }

    @MainActor
    final class LoginItem: LoginItemControlling {
        var status: LoginItemStatus = .enabled
        func register() throws {}
        func unregister() throws {}
        func openSystemSettings() {}
    }

    struct Notifier: UserNotifying {
        func permission() async -> NotificationPermission { .allowed }
        func requestPermission() async throws -> Bool { true }
        func deliver(title: String, body: String) async throws {}
    }
}
