import Foundation

/// Joins the three system integrations into one reading of the machine.
///
/// Ports and processes are read concurrently because neither depends on the other, and the
/// join happens in memory, so a refresh costs two short-lived child processes in total.
actor SystemScanner: SystemScanning {
    private let portScanner: PortScanning
    private let processInspector: ProcessInspecting
    private let detector: FrameworkDetecting

    init(portScanner: PortScanning, processInspector: ProcessInspecting, detector: FrameworkDetecting) {
        self.portScanner = portScanner
        self.processInspector = processInspector
        self.detector = detector
    }

    func scan() async throws -> SystemSnapshot {
        async let portsTask = portScanner.listeningPorts()
        async let processesTask = processInspector.runningProcesses()

        let ports = try await portsTask
        let processes = try await processesTask

        let services = Self.makeServices(ports: ports, processes: processes, detector: detector)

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
        detector: FrameworkDetecting
    ) -> [DevService] {
        var grouped: [String: [ListeningPort]] = [:]
        var order: [String] = []

        for port in ports {
            let key = "\(port.networkProtocol.rawValue):\(port.port):\(port.pid)"
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(port)
        }

        let services: [DevService] = order.compactMap { key in
            guard let group = grouped[key], let first = group.first else { return nil }
            let process = processes[first.pid]

            return DevService(
                port: first.port,
                networkProtocol: first.networkProtocol,
                addresses: sortedAddresses(group.map(\.address)),
                pid: first.pid,
                fallbackProcessName: first.processName,
                process: process,
                framework: detector.detect(process: process, port: first)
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
