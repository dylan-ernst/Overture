import Foundation

/// Shared number and duration formatting, so the same value never appears two ways.
enum Format {
    private static let megabyte = 1024.0 * 1024.0

    /// Formatted without a shared Formatter instance, which would be mutable state on a
    /// type that is not Sendable.
    static func memory(_ bytes: UInt64) -> String {
        guard bytes > 0 else { return "0 MB" }
        let megabytes = Double(bytes) / megabyte
        if megabytes >= 1024 {
            return String(format: "%.2f GB", megabytes / 1024)
        }
        if megabytes >= 100 {
            return String(format: "%.0f MB", megabytes)
        }
        return String(format: "%.1f MB", megabytes)
    }

    static func cpu(_ percent: Double) -> String {
        percent < 0.05 ? "0%" : String(format: "%.1f%%", percent)
    }

    /// Compact uptime: "42s", "17m", "3h 05m", "2d 4h".
    static func uptime(_ seconds: TimeInterval) -> String {
        guard seconds >= 1 else { return "just now" }

        let total = Int(seconds)
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        let secondsPart = total % 60

        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return String(format: "%dh %02dm", hours, minutes) }
        if minutes > 0 { return "\(minutes)m" }
        return "\(secondsPart)s"
    }

    static func relative(_ date: Date, now: Date = Date()) -> String {
        let elapsed = now.timeIntervalSince(date)
        guard elapsed >= 1 else { return "now" }
        return "\(uptime(elapsed)) ago"
    }

    static func addressList(_ addresses: [String]) -> String {
        addresses.map { $0 == "*" ? "all interfaces" : $0 }.joined(separator: ", ")
    }
}
