import Foundation

/// Turns `brew services` output into values. Pure, so every quirk is pinned down in tests.
enum HomebrewOutputParser {
    /// The fields read from `brew services info --all --json`. Every one but the name is
    /// optional, so a brew that leaves one out costs that field and not the row.
    private struct InfoEntry: Decodable {
        let name: String?
        let running: Bool?
        let pid: Int?
        let exitCode: Int?
        let user: String?
        let status: String?
        let file: String?
        let command: String?
        let logPath: String?
        let errorLogPath: String?
    }

    struct UnreadableOutput: Error, LocalizedError {
        var errorDescription: String? { "brew services printed output Overture could not read." }
    }

    /// A brew with no services may print nothing at all, which is an empty list, not an error.
    static func services(from output: String, prefix: String) throws -> [HomebrewService] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let data = trimmed.data(using: .utf8),
              let entries = try? decoder.decode([InfoEntry].self, from: data)
        else { throw UnreadableOutput() }

        return entries.compactMap { entry in
            guard let name = entry.name, !name.isEmpty else { return nil }
            return HomebrewService(
                name: name,
                prefix: prefix,
                status: entry.status.flatMap { HomebrewService.Status(rawValue: $0.lowercased()) } ?? .unknown,
                isRunning: entry.running ?? false,
                // Homebrew reports no pid as null, but a stale 0 or -1 is not a process either.
                pid: entry.pid.flatMap { $0 > 0 && $0 <= Int(Int32.max) ? Int32($0) : nil },
                exitCode: entry.exitCode,
                user: entry.user,
                plistPath: entry.file,
                command: entry.command,
                logPath: entry.logPath,
                errorLogPath: entry.errorLogPath
            )
        }
    }

    /// Homebrew's first error line, without its "Error: " prefix, or the fallback when it
    /// said nothing useful.
    static func failureMessage(from standardError: String, fallback: String) -> String {
        let lines = standardError
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let line = lines.first { $0.hasPrefix("Error:") } ?? lines.last
        guard let line else { return fallback }
        let message = line.hasPrefix("Error:") ? String(line.dropFirst("Error:".count)).trimmingCharacters(in: .whitespaces) : line
        return message.isEmpty ? fallback : message
    }
}
