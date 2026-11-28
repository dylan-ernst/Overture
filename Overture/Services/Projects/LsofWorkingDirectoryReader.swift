import Foundation

/// Reads working directories with `lsof`, which reports them for the current user's own
/// processes without any privileges. Developer servers are always the user's own.
///
/// Every pid goes into one call rather than one call per pid, the same rule the process
/// inspector follows. The pid list is bounded by the number of listening sockets on the
/// machine, which is tens, so it cannot approach the argument length limit.
struct LsofWorkingDirectoryReader: WorkingDirectoryReading {
    static let executablePath = "/usr/sbin/lsof"

    /// A safety valve on the argument list rather than an expected limit.
    static let maximumPIDsPerCall = 512

    private let runner: CommandRunning

    init(runner: CommandRunning) {
        self.runner = runner
    }

    func workingDirectories(for pids: [Int32]) async throws -> [Int32: String] {
        let unique = Array(Set(pids)).sorted().prefix(Self.maximumPIDsPerCall)
        guard !unique.isEmpty else { return [:] }

        let result = try await runner.run(
            Command(
                path: Self.executablePath,
                arguments: [
                    "-a",
                    "-w",
                    "-p", unique.map(String.init).joined(separator: ","),
                    "-d", "cwd",
                    "-F", "pfn",
                ],
                timeout: .seconds(8)
            )
        )

        // lsof exits non-zero when it could not read one of the processes, which is the
        // normal case without root. Partial output is still correct for the rest.
        return LsofCwdParser.parse(result.standardOutput)
    }
}
