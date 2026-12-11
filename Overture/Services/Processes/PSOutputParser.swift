import Foundation

/// Parses `ps` output.
///
/// Two passes rather than one, because only the last column may contain spaces. The first
/// pass ends in `comm`, which macOS prints as the absolute executable path, and the second
/// ends in `args`, the full command line. Merging them by pid gives both without guessing
/// where the path stops and the arguments start.
enum PSOutputParser {
    struct Row: Equatable {
        let pid: Int32
        let parentPID: Int32
        let processGroup: Int32
        let user: String
        let cpuPercent: Double
        let residentMemoryBytes: UInt64
        let uptime: TimeInterval
        let executablePath: String
    }

    private static let fixedFieldCount = 7

    /// Splits a line into the fixed leading fields and whatever remains.
    private static func split(_ line: String, fixedFields: Int) -> (fields: [Substring], remainder: String)? {
        var fields: [Substring] = []
        var remainder = Substring(line)

        while fields.count < fixedFields {
            remainder = remainder.drop(while: { $0 == " " || $0 == "\t" })
            guard !remainder.isEmpty else { return nil }
            let field = remainder.prefix(while: { $0 != " " && $0 != "\t" })
            fields.append(field)
            remainder = remainder.dropFirst(field.count)
        }

        let tail = String(remainder.drop(while: { $0 == " " || $0 == "\t" }))
        guard !tail.isEmpty else { return nil }
        return (fields, tail)
    }

    /// `ps -axww -o pid=,ppid=,pgid=,user=,pcpu=,rss=,etime=,comm=`
    static func parseRows(_ output: String) -> [Int32: Row] {
        var rows: [Int32: Row] = [:]
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let row = parseRow(String(line)) else { continue }
            rows[row.pid] = row
        }
        return rows
    }

    static func parseRow(_ line: String) -> Row? {
        guard let (fields, executablePath) = split(line, fixedFields: fixedFieldCount) else { return nil }
        guard
            let pid = Int32(fields[0]),
            let parentPID = Int32(fields[1]),
            let processGroup = Int32(fields[2]),
            let cpuPercent = Double(fields[4]),
            let residentKilobytes = UInt64(fields[5]),
            let uptime = parseElapsedTime(String(fields[6]))
        else { return nil }

        return Row(
            pid: pid,
            parentPID: parentPID,
            processGroup: processGroup,
            user: String(fields[3]),
            cpuPercent: cpuPercent,
            residentMemoryBytes: residentKilobytes * 1024,
            uptime: uptime,
            executablePath: executablePath
        )
    }

    /// `ps -axww -o pid=,args=`
    static func parseCommandLines(_ output: String) -> [Int32: String] {
        var commandLines: [Int32: String] = [:]
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard
                let (fields, commandLine) = split(String(line), fixedFields: 1),
                let pid = Int32(fields[0])
            else { continue }
            commandLines[pid] = commandLine
        }
        return commandLines
    }

    /// Joins the two passes. A process missing from either pass exited between the calls
    /// and is dropped rather than reported with half its details.
    static func merge(rows: [Int32: Row], commandLines: [Int32: String]) -> [Int32: SystemProcess] {
        rows.compactMapValues { row in
            SystemProcess(
                pid: row.pid,
                parentPID: row.parentPID,
                user: row.user,
                cpuPercent: row.cpuPercent,
                residentMemoryBytes: row.residentMemoryBytes,
                uptime: row.uptime,
                executablePath: row.executablePath,
                commandLine: commandLines[row.pid] ?? row.executablePath,
                processGroup: row.processGroup
            )
        }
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
}
