import Foundation

/// Reads every process in one `ps` call rather than one call per pid, so a refresh costs
/// a single short-lived child process no matter how many services are running.
struct PSProcessInspector: ProcessInspecting {
    static let executablePath = "/bin/ps"

    private let runner: CommandRunning

    init(runner: CommandRunning) {
        self.runner = runner
    }

    func runningProcesses() async throws -> [Int32: SystemProcess] {
        let result = try await runner.run(
            Command(
                path: Self.executablePath,
                arguments: ["-axww", "-o", "pid=,ppid=,user=,pcpu=,rss=,etime=,args="],
                timeout: .seconds(8)
            )
        )

        guard result.succeeded || !result.standardOutput.isEmpty else {
            throw CommandError.launchFailed(result.standardError.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        return PSOutputParser.parse(result.standardOutput)
    }
}
