import Foundation

/// Turns docker CLI output into values. Pure, so every quirk is pinned down in tests.
enum DockerOutputParser {
    /// More ports than this in one published range is not worth listing one by one.
    static let maximumPortsPerRange = 64

    // MARK: Containers

    /// The fields read from `docker ps --format '{{json .}}'`. Every one is optional, so a
    /// CLI that leaves one out costs that field and not the row.
    private struct PSLine: Decodable {
        let ID: String?
        let Names: String?
        let Image: String?
        let State: String?
        let Status: String?
        let Ports: String?
        let Labels: String?
    }

    /// One JSON object per line. A line that is not one, or has no id, is skipped.
    static func containers(from output: String) -> [DockerContainer] {
        let decoder = JSONDecoder()
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            guard let data = line.data(using: .utf8),
                  let row = try? decoder.decode(PSLine.self, from: data),
                  let id = row.ID, !id.isEmpty
            else { return nil }

            let status = row.Status ?? ""
            let labels = self.labels(from: row.Labels ?? "")
            var container = DockerContainer(
                id: id,
                // A container can carry several names; the first is the one people use.
                name: (row.Names ?? "").split(separator: ",").first.map(String.init) ?? String(id.prefix(12)),
                image: row.Image ?? "",
                state: state(named: row.State, status: status),
                statusText: status,
                ports: ports(from: row.Ports ?? ""),
                composeProject: labels["com.docker.compose.project"],
                composeService: labels["com.docker.compose.service"]
            )
            container.composeWorkingDirectory = labels["com.docker.compose.project.working_dir"]
            container.composeConfigFiles = (labels["com.docker.compose.project.config_files"] ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return container
        }
    }

    /// Prefers the `State` field, and falls back to the wording of `Status` for a CLI that
    /// predates it, so an old install still sorts running from stopped.
    static func state(named name: String?, status: String) -> DockerContainer.State {
        if let name, let state = DockerContainer.State(rawValue: name.lowercased()) {
            return state
        }
        let lowered = status.lowercased()
        if lowered.contains("(paused)") { return .paused }
        if lowered.hasPrefix("up") { return .running }
        if lowered.hasPrefix("restarting") { return .restarting }
        if lowered.hasPrefix("created") { return .created }
        if lowered.hasPrefix("removal") { return .removing }
        if lowered.hasPrefix("dead") { return .dead }
        return .exited
    }

    /// `com.docker.compose.project=shop,com.docker.compose.service=db`. Docker joins labels
    /// with commas and does not escape them, and Compose's `config_files` value is itself a
    /// comma separated list, so a piece with no `=` is the rest of the previous value.
    static func labels(from text: String) -> [String: String] {
        var result: [String: String] = [:]
        var lastKey: String?
        for piece in text.split(separator: ",", omittingEmptySubsequences: false) {
            guard let equals = piece.firstIndex(of: "=") else {
                if let lastKey { result[lastKey, default: ""] += ",\(piece)" }
                continue
            }
            let key = piece[..<equals].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else {
                lastKey = nil
                continue
            }
            result[key] = String(piece[piece.index(after: equals)...])
            lastKey = key
        }
        return result
    }

    // MARK: Stats

    private struct StatsLine: Decodable {
        let ID: String?
        let Container: String?
        let CPUPerc: String?
        let MemUsage: String?
    }

    /// `docker stats --no-stream --no-trunc --format '{{json .}}'`, keyed by container id.
    /// A row with an unreadable figure is dropped rather than shown as zero.
    static func stats(from output: String) -> [String: DockerStats] {
        let decoder = JSONDecoder()
        var result: [String: DockerStats] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let data = line.data(using: .utf8),
                  let row = try? decoder.decode(StatsLine.self, from: data),
                  let id = row.ID ?? row.Container, !id.isEmpty,
                  let cpu = percent(row.CPUPerc ?? ""),
                  let memory = memoryUsage(row.MemUsage ?? "")
            else { continue }
            result[id] = DockerStats(cpuPercent: cpu, memoryBytes: memory.used, memoryLimitBytes: memory.limit)
        }
        return result
    }

    /// "12.34%". Docker prints "--" for a container that stopped mid-sample, which is nil.
    static func percent(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix("%"), let value = Double(trimmed.dropLast()), value >= 0 else { return nil }
        return value
    }

    /// "24.5MiB / 7.66GiB".
    static func memoryUsage(_ text: String) -> (used: UInt64, limit: UInt64)? {
        let halves = text.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        guard halves.count == 2, let used = bytes(halves[0]), let limit = bytes(halves[1]) else { return nil }
        return (used, limit)
    }

    /// "512B", "24.5MiB", "1.2GB". Docker uses binary units for memory; decimal ones are
    /// accepted too, since its other columns use them.
    static func bytes(_ text: String) -> UInt64? {
        let units: [(String, Double)] = [
            ("KiB", 1024), ("MiB", 1024 * 1024), ("GiB", 1024 * 1024 * 1024), ("TiB", 1024 * 1024 * 1024 * 1024),
            ("kB", 1000), ("KB", 1000), ("MB", 1_000_000), ("GB", 1_000_000_000), ("TB", 1_000_000_000_000),
            ("B", 1),
        ]
        for (suffix, multiplier) in units where text.hasSuffix(suffix) {
            guard let value = Double(text.dropLast(suffix.count)), value >= 0, value.isFinite else { return nil }
            return UInt64(value * multiplier)
        }
        return nil
    }

    // MARK: Ports

    /// `0.0.0.0:5432->5432/tcp, :::5432->5432/tcp, 6379/tcp`. IPv4 and IPv6 bindings of one
    /// port are both kept here; `DockerContainer.publishedPorts` folds them for display.
    static func ports(from text: String) -> [DockerPortMapping] {
        text.split(separator: ",").flatMap { entry in
            mappings(from: entry.trimmingCharacters(in: .whitespaces))
        }
    }

    private static func mappings(from entry: String) -> [DockerPortMapping] {
        let (portPart, networkProtocol) = splitProtocol(entry)

        guard let arrow = portPart.range(of: "->") else {
            // Exposed only: "6379" or "8000-8001".
            return portRange(portPart).map {
                DockerPortMapping(hostIP: nil, hostPort: nil, containerPort: $0, networkProtocol: networkProtocol)
            }
        }

        let host = String(portPart[..<arrow.lowerBound])
        let containerPorts = portRange(String(portPart[arrow.upperBound...]))
        // The host side ends in ":port"; whatever is before the last colon is the address,
        // which for IPv6 ("::") itself contains colons.
        guard let colon = host.lastIndex(of: ":") else { return [] }
        let address = String(host[..<colon])
        let hostPorts = portRange(String(host[host.index(after: colon)...]))
        guard !hostPorts.isEmpty, hostPorts.count == containerPorts.count else { return [] }

        return zip(hostPorts, containerPorts).map {
            DockerPortMapping(
                hostIP: address.isEmpty ? nil : address,
                hostPort: $0,
                containerPort: $1,
                networkProtocol: networkProtocol
            )
        }
    }

    private static func splitProtocol(_ entry: String) -> (String, String) {
        guard let slash = entry.lastIndex(of: "/") else { return (entry, "tcp") }
        return (String(entry[..<slash]), String(entry[entry.index(after: slash)...]))
    }

    /// "5432" or "8000-8001". Anything else, or a range past the cap, gives nothing.
    static func portRange(_ text: String) -> [Int] {
        let bounds = text.split(separator: "-", omittingEmptySubsequences: false)
        let numbers = bounds.compactMap { Int($0) }.filter { (1...65_535).contains($0) }
        guard numbers.count == bounds.count else { return [] }

        switch numbers.count {
        case 1:
            return numbers
        case 2 where numbers[0] <= numbers[1] && numbers[1] - numbers[0] < maximumPortsPerRange:
            return Array(numbers[0]...numbers[1])
        default:
            return []
        }
    }

    // MARK: Daemon

    /// Docker's wording when the CLI is there but nothing answers on the socket.
    static func meansDaemonIsDown(_ standardError: String) -> Bool {
        let lowered = standardError.lowercased()
        return [
            "cannot connect to the docker daemon",
            "is the docker daemon running",
            "error during connect",
            "connection refused",
        ].contains { lowered.contains($0) }
    }

    /// The first line worth showing from a failed command, with docker's "Error response
    /// from daemon:" prefix dropped since the screen already says it came from Docker.
    static func failureMessage(from standardError: String, fallback: String) -> String {
        let line = standardError
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        guard var line else { return fallback }
        for prefix in ["Error response from daemon: ", "Error: "] where line.hasPrefix(prefix) {
            line.removeFirst(prefix.count)
        }
        return line
    }

    // MARK: Logs

    /// Interleaves `docker logs --timestamps` output from both streams by time, keeping the
    /// newest `limit` lines. Docker writes the container's stdout and stderr to its own two
    /// streams, and the timestamps are the only way to put them back in order.
    static func logLines(standardOutput: String, standardError: String, limit: Int) -> [DockerLogLine] {
        let lines = timestampedLines(standardOutput, isError: false)
            + timestampedLines(standardError, isError: true)
        // Stable, so lines with the same timestamp keep their stream's order.
        let sorted = lines.enumerated()
            .sorted { ($0.element.sortKey, $0.offset) < ($1.element.sortKey, $1.offset) }
            .map(\.element)
        return Array(sorted.suffix(limit))
    }

    private static func timestampedLines(_ text: String, isError: Bool) -> [DockerLogLine] {
        text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { raw in
            var line = String(raw)
            if line.hasSuffix("\r") { line.removeLast() }
            guard !line.isEmpty else { return nil }

            guard let space = line.firstIndex(of: " "),
                  let key = sortKey(forTimestamp: String(line[..<space]))
            else {
                // No timestamp: keep the text and sort it first rather than drop it.
                return DockerLogLine(sortKey: "", text: line, isError: isError)
            }
            return DockerLogLine(sortKey: key, text: String(line[line.index(after: space)...]), isError: isError)
        }
    }

    /// `2026-12-02T21:04:05.12345Z` becomes `2026-12-02T21:04:05.123450000`. Docker trims
    /// trailing zeros from the fraction, so the raw strings do not sort as text.
    static func sortKey(forTimestamp stamp: String) -> String? {
        guard stamp.count >= 20, stamp.hasSuffix("Z") else { return nil }
        let body = stamp.dropLast()
        let seconds = body.prefix(19)
        guard seconds.count == 19, seconds.dropFirst(10).first == "T" else { return nil }

        var fraction = ""
        let rest = body.dropFirst(19)
        if rest.first == "." {
            fraction = String(rest.dropFirst())
            guard fraction.allSatisfy(\.isNumber), fraction.count <= 9 else { return nil }
        } else if !rest.isEmpty {
            return nil
        }
        return "\(seconds).\(fraction.padding(toLength: 9, withPad: "0", startingAt: 0))"
    }
}

/// One line of container output, marked with the stream it came from.
struct DockerLogLine: Sendable, Hashable {
    /// Orders lines from both streams; empty for a line that carried no timestamp.
    let sortKey: String
    let text: String
    let isError: Bool
}
