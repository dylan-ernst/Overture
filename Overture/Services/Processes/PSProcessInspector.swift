import Foundation

/// Reads every process in two `ps` calls rather than one call per pid, so a refresh costs
/// two short lived child processes no matter how many services are running.
struct PSProcessInspector: ProcessInspecting {
    static let executablePath = "/bin/ps"

    private let runner: CommandRunning
    private let pathResolver: ProcessPathResolving

    init(runner: CommandRunning, pathResolver: ProcessPathResolving = LibprocPathResolver()) {
        self.runner = runner
        self.pathResolver = pathResolver
    }

    func runningProcesses() async throws -> [Int32: SystemProcess] {
        async let detailsTask = run(["-axww", "-o", "pid=,ppid=,pgid=,user=,pcpu=,rss=,etime=,comm="])
        async let argumentsTask = run(["-axww", "-o", "pid=,args="])

        let details = try await detailsTask
        let arguments = try await argumentsTask

        let processes = PSOutputParser.merge(
            rows: PSOutputParser.parseRows(details),
            commandLines: PSOutputParser.parseCommandLines(arguments)
        )

        return resolveMissingPaths(in: processes)
    }

    /// Only the rows `ps` could not give an absolute path for, which is a handful out of
    /// several hundred, so the syscall cost stays negligible.
    private func resolveMissingPaths(in processes: [Int32: SystemProcess]) -> [Int32: SystemProcess] {
        processes.mapValues { process in
            guard !process.executablePath.hasPrefix("/"),
                  let resolved = pathResolver.path(for: process.pid)
            else { return process }

            return SystemProcess(
                pid: process.pid,
                parentPID: process.parentPID,
                user: process.user,
                cpuPercent: process.cpuPercent,
                residentMemoryBytes: process.residentMemoryBytes,
                uptime: process.uptime,
                executablePath: resolved,
                commandLine: process.commandLine,
                processGroup: process.processGroup
            )
        }
    }

    private func run(_ arguments: [String]) async throws -> String {
        let result = try await runner.run(
            Command(path: Self.executablePath, arguments: arguments, timeout: .seconds(8))
        )

        guard result.succeeded || !result.standardOutput.isEmpty else {
            throw CommandError.launchFailed(result.standardError.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        return result.standardOutput
    }
}
