import Foundation

/// Parses `lsof -F pfn -d cwd` field output into a working directory per pid.
///
/// Same reasoning as `LsofFieldParser`: field output tags each value with a letter, so a
/// path containing spaces cannot shift a column. The `f` field is checked rather than
/// assumed, so a future argument change cannot quietly turn some other descriptor's path
/// into a project root.
enum LsofCwdParser {
    static func parse(_ output: String) -> [Int32: String] {
        var directories: [Int32: String] = [:]
        var pid: Int32?
        var isCurrentDirectory = false

        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())

            switch tag {
            case "p":
                pid = Int32(value)
                isCurrentDirectory = false
            case "f":
                isCurrentDirectory = value == "cwd"
            case "n":
                guard let pid, isCurrentDirectory, value.hasPrefix("/") else { continue }
                directories[pid] = value
            default:
                continue
            }
        }

        return directories
    }
}
