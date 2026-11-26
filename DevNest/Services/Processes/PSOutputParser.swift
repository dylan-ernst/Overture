import Foundation

/// Parses `ps -axww -o pid=,ppid=,user=,pcpu=,rss=,etime=,args=`.
///
/// The six fixed columns are read positionally and everything after them is the command
/// line, which is the only field allowed to contain spaces.
enum PSOutputParser {
    static let fixedFieldCount = 6

    static func parse(
        _ output: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [Int32: SystemProcess] {
        var processes: [Int32: SystemProcess] = [:]

        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let process = parseLine(String(line), fileExists: fileExists) else { continue }
            processes[process.pid] = process
        }

        return processes
    }

    static func parseLine(
        _ line: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> SystemProcess? {
        var fields: [Substring] = []
        var remainder = Substring(line)

        while fields.count < fixedFieldCount {
            remainder = remainder.drop(while: { $0 == " " || $0 == "\t" })
            guard !remainder.isEmpty else { return nil }
            let field = remainder.prefix(while: { $0 != " " && $0 != "\t" })
            fields.append(field)
            remainder = remainder.dropFirst(field.count)
        }

        let commandLine = String(remainder.drop(while: { $0 == " " || $0 == "\t" }))
        guard !commandLine.isEmpty else { return nil }

        guard
            let pid = Int32(fields[0]),
            let parentPID = Int32(fields[1]),
            let cpuPercent = Double(fields[3]),
            let residentKilobytes = UInt64(fields[4]),
            let uptime = parseElapsedTime(String(fields[5]))
        else { return nil }

        return SystemProcess(
            pid: pid,
            parentPID: parentPID,
            user: String(fields[2]),
            cpuPercent: cpuPercent,
            residentMemoryBytes: residentKilobytes * 1024,
            uptime: uptime,
            executablePath: executablePath(from: commandLine, fileExists: fileExists),
            commandLine: commandLine
        )
    }

    /// `ps` elapsed time is `[[dd-]hh:]mm:ss`.
    static func parseElapsedTime(_ raw: String) -> TimeInterval? {
        var days = 0.0
        var rest = raw

        if let dash = raw.firstIndex(of: "-") {
            guard let parsedDays = Double(raw[raw.startIndex..<dash]) else { return nil }
            days = parsedDays
            rest = String(raw[raw.index(after: dash)...])
        }

        let parts = rest.split(separator: ":").map(String.init)
        guard (1...3).contains(parts.count) else { return nil }

        var seconds = 0.0
        for part in parts {
            guard let value = Double(part) else { return nil }
            seconds = seconds * 60 + value
        }

        return days * 86_400 + seconds
    }

    /// argv[0] is normally the executable path, but a path can contain spaces. Extend the
    /// candidate one space at a time, up to a small bound, until one exists on disk.
    static func executablePath(from commandLine: String, fileExists: (String) -> Bool) -> String {
        let pieces = commandLine.split(separator: " ", omittingEmptySubsequences: false)
        guard let first = pieces.first else { return commandLine }

        var candidate = String(first)
        if fileExists(candidate) { return candidate }

        let maximumExtraPieces = 6
        for piece in pieces.dropFirst().prefix(maximumExtraPieces) {
            candidate += " " + piece
            if fileExists(candidate) { return candidate }
        }

        return String(first)
    }
}
