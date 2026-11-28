import Foundation

/// Joins the system integrations into one reading of the machine.
///
/// Ports and processes are read concurrently because neither depends on the other. Working
/// directories are read afterwards, because that call needs the listener pids the port scan
/// found. A refresh therefore costs three short-lived child processes, and the joining and
/// project resolution happen in memory.
actor SystemScanner: SystemScanning {
    private let portScanner: PortScanning
    private let processInspector: ProcessInspecting
    private let detector: FrameworkDetecting
    private let directoryReader: WorkingDirectoryReading
    private let projectResolver: ProjectResolving

    init(
        portScanner: PortScanning,
        processInspector: ProcessInspecting,
        detector: FrameworkDetecting,
        directoryReader: WorkingDirectoryReading,
        projectResolver: ProjectResolving
    ) {
        self.portScanner = portScanner
        self.processInspector = processInspector
        self.detector = detector
        self.directoryReader = directoryReader
        self.projectResolver = projectResolver
    }

    func scan() async throws -> SystemSnapshot {
        async let portsTask = portScanner.listeningPorts()
        async let processesTask = processInspector.runningProcesses()

        let ports = try await portsTask
        let processes = try await processesTask

        // Only listeners need a working directory, so this asks about a handful of pids
        // rather than every process on the machine. A failure here costs the project
        // names and nothing else, so it must not fail the whole scan.
        let directories = (try? await directoryReader.workingDirectories(for: ports.map(\.pid))) ?? [:]

        let services = Self.makeServices(
            ports: ports,
            processes: processes,
            detector: detector,
            workingDirectories: directories,
            projectResolver: projectResolver
        )

        return SystemSnapshot(
            services: services,
            processes: Array(processes.values),
            conflicts: Self.findConflicts(in: services),
            capturedAt: Date()
        )
    }

    /// One process listening on both IPv4 and IPv6 is one service, not two rows.
    static func makeServices(
        ports: [ListeningPort],
        processes: [Int32: SystemProcess],
        detector: FrameworkDetecting,
        workingDirectories: [Int32: String] = [:],
        projectResolver: ProjectResolving? = nil
    ) -> [DevService] {
        var grouped: [String: [ListeningPort]] = [:]
        var order: [String] = []

        for port in ports {
            let key = "\(port.networkProtocol.rawValue):\(port.port):\(port.pid)"
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(port)
        }

        // One resolve per pid, cached, because a project with several listeners would
        // otherwise walk the same directory tree once per row.
        var projectsByPID: [Int32: ProjectLocation?] = [:]

        let services: [DevService] = order.compactMap { key in
            guard let group = grouped[key], let first = group.first else { return nil }
            let process = processes[first.pid]

            let project: ProjectLocation?
            if let cached = projectsByPID[first.pid] {
                project = cached
            } else {
                let directory = workingDirectories[first.pid]
                project = directory.flatMap { projectResolver?.resolve(workingDirectory: $0) }
                projectsByPID[first.pid] = project
            }

            return DevService(
                port: first.port,
                networkProtocol: first.networkProtocol,
                addresses: sortedAddresses(group.map(\.address)),
                pid: first.pid,
                fallbackProcessName: first.processName,
                process: process,
                framework: detector.detect(process: process, port: first),
                project: project
            )
        }

        return services.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    /// Wildcard binds are the most useful thing to show, then loopback, then the rest.
    static func sortedAddresses(_ addresses: [String]) -> [String] {
        let rank: (String) -> Int = { address in
            switch address {
            case "*", "0.0.0.0", "::": 0
            case "127.0.0.1": 1
            case "::1": 2
            default: 3
            }
        }
        return Array(Set(addresses)).sorted { lhs, rhs in
            rank(lhs) == rank(rhs) ? lhs < rhs : rank(lhs) < rank(rhs)
        }
    }

    /// A conflict is one port number held by more than one process.
    static func findConflicts(in services: [DevService]) -> [PortConflict] {
        Dictionary(grouping: services, by: \.port)
            .filter { Set($0.value.map(\.pid)).count > 1 }
            .map { PortConflict(port: $0.key, services: $0.value.sorted { $0.pid < $1.pid }) }
            .sorted { $0.port < $1.port }
    }
}
