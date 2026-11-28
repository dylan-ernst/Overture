import Foundation
import Observation

struct ActivityEvent: Identifiable, Sendable, Hashable {
    enum Kind: Sendable, Hashable {
        case info
        case success
        case warning
        case failure

        var symbolName: String {
            switch self {
            case .info: "info.circle"
            case .success: "checkmark.circle"
            case .warning: "exclamationmark.triangle"
            case .failure: "xmark.octagon"
            }
        }

        var tone: AccentTone {
            switch self {
            case .info: .blue
            case .success: .green
            case .warning: .orange
            case .failure: .red
            }
        }
    }

    let id = UUID()
    let date: Date
    let kind: Kind
    let message: String
}

/// Recent things Overture did or noticed, newest first.
///
/// Bounded on purpose: this is a window on the session, not a log file.
@MainActor
@Observable
final class ActivityLog {
    private(set) var events: [ActivityEvent] = []
    private let limit: Int

    init(limit: Int = 50) {
        self.limit = limit
    }

    func record(_ kind: ActivityEvent.Kind, _ message: String, at date: Date = Date()) {
        events.insert(ActivityEvent(date: date, kind: kind, message: message), at: 0)
        if events.count > limit {
            events.removeLast(events.count - limit)
        }
    }

    func clear() {
        events.removeAll()
    }
}
