import Foundation
import Observation

/// The Logs screen's filter tabs. System events have no tab of their own, so they appear
/// only under All.
enum LogFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case services
    case ports
    case projects

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .services: "Services"
        case .ports: "Ports"
        case .projects: "Projects"
        }
    }

    func includes(_ event: ActivityEvent) -> Bool {
        switch self {
        case .all: true
        case .services: event.subject.category == .services
        case .ports: event.subject.category == .ports
        case .projects: event.subject.category == .projects
        }
    }
}

/// Filter, search and follow state for the Logs screen, over the session's `ActivityLog`.
@MainActor
@Observable
final class LogsViewModel {
    var filter: LogFilter = .all
    var query = ""

    private let activity: ActivityLog
    /// The list as it stood when the user paused, or nil while following live.
    private var pausedEvents: [ActivityEvent]?

    init(activity: ActivityLog) {
        self.activity = activity
    }

    var isLive: Bool { pausedEvents == nil }

    /// Pausing freezes the list so a row stops moving under the reader; resuming catches
    /// up on everything that arrived meanwhile.
    func toggleLive() {
        pausedEvents = isLive ? activity.events : nil
    }

    /// Events recorded since the pause, which the Live button counts.
    var newWhilePaused: Int {
        guard let pausedEvents else { return 0 }
        guard let newestSeen = pausedEvents.first,
              let index = activity.events.firstIndex(where: { $0.id == newestSeen.id }) else {
            // Nothing was showing, or the newest one seen has since aged out of the log.
            return activity.events.count
        }
        return index
    }

    /// Newest first, after the filter tab and the search.
    var visibleEvents: [ActivityEvent] {
        let source = pausedEvents ?? activity.events
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)

        return source.filter { event in
            guard filter.includes(event) else { return false }
            guard !needle.isEmpty else { return true }
            return event.message.localizedCaseInsensitiveContains(needle)
                || event.subject.tagTitle.localizedCaseInsensitiveContains(needle)
        }
    }

    var hasAnyEvents: Bool { !(pausedEvents ?? activity.events).isEmpty }

    /// True when the log has entries but the tab or search hides all of them.
    var isEmptyBecauseOfFilter: Bool { hasAnyEvents && visibleEvents.isEmpty }

    /// Clears the session's log, which the Overview's recent activity reads too.
    func clear() {
        activity.clear()
        if pausedEvents != nil { pausedEvents = [] }
    }

    /// Exports what is on screen, so a filtered view exports as filtered.
    func exportText(timeZone: TimeZone = .current) -> String {
        LogExport.text(for: visibleEvents, timeZone: timeZone)
    }
}

/// Plain text export: one line per event, oldest first, as a log file reads.
enum LogExport {
    static func text(for events: [ActivityEvent], timeZone: TimeZone = .current) -> String {
        // Built per export rather than shared: a DateFormatter is mutable and not Sendable.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        return events.reversed()
            .map { event in
                let level = levelName(event.kind).padding(toLength: 7, withPad: " ", startingAt: 0)
                return "\(formatter.string(from: event.date))  \(level)  [\(event.subject.tagTitle)]  \(event.message)"
            }
            .joined(separator: "\n")
            + (events.isEmpty ? "" : "\n")
    }

    static func levelName(_ kind: ActivityEvent.Kind) -> String {
        switch kind {
        case .info: "INFO"
        case .success: "OK"
        case .warning: "WARNING"
        case .failure: "ERROR"
        }
    }

    /// "Overture Activity 2026-12-02 14.03.log". Dots, not colons, which Finder shows as slashes.
    static func suggestedFileName(at date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return "Overture Activity \(formatter.string(from: date)).log"
    }
}
