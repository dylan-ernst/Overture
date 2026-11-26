import Foundation

/// Discovers listening sockets with `lsof`, which ships with macOS and needs no privileges
/// to see the current user's own processes. Developer servers are always the user's own.
struct LsofPortScanner: PortScanning {
    static let executablePath = "/usr/sbin/lsof"

    private let runner: CommandRunning
    private let includeUDP: Bool

    init(runner: CommandRunning, includeUDP: Bool = false) {
        self.runner = runner
        self.includeUDP = includeUDP
    }

    func listeningPorts() async throws -> [ListeningPort] {
        var ports = try await scan(arguments: ["-nP", "-w", "+c", "0", "-iTCP", "-sTCP:LISTEN", "-F", "pcPn"])

        if includeUDP {
            ports += try await scan(arguments: ["-nP", "-w", "+c", "0", "-iUDP", "-F", "pcPn"])
        }

        return ports
    }

    private func scan(arguments: [String]) async throws -> [ListeningPort] {
        let result = try await runner.run(
            Command(path: Self.executablePath, arguments: arguments, timeout: .seconds(8))
        )

        // lsof exits non-zero when it could not read some other user's process, which is the
        // normal case without root. Partial output is still correct for everything it did read.
        return LsofFieldParser.parse(result.standardOutput)
    }
}
