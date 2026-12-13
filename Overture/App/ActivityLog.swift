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
    /// What the event is about, which gives the Logs screen its tag and its filter.
    var subject: ActivitySubject = .system
}

/// What an activity event is about. Recorded by the code that knows, so the Logs screen
/// never has to guess from the wording of a message.
enum ActivitySubject: Sendable, Hashable {
    /// Overture itself: scans, storage.
    case system
    /// A listening port appearing, disappearing or being contested.
    case port(Int)
    /// A service started, stopped or acted on, with the project it belongs to when known.
    case service(ActivityProject?)
    /// A workspace or its configuration.
    case workspace

    /// The Logs screen filter this event falls under. System events have none, so they
    /// show only under All.
    var category: ActivityCategory? {
        switch self {
        case .system: nil
        case .port: .ports
        case .service: .services
        case .workspace: .projects
        }
    }

    /// The text on the event's tag.
    var tagTitle: String {
        switch self {
        case .system: "System"
        case .port(let port): "Port \(port)"
        case .service(let project): project?.name ?? "Service"
        case .workspace: "Workspace"
        }
    }
}

enum ActivityCategory: Sendable, Hashable {
    case services
    case ports
    case projects
}

/// The project an event belongs to, copied by value when the event is recorded so a later
/// rename or delete never rewrites history.
struct ActivityProject: Sendable, Hashable {
    let name: String
    let directoryPath: String
    /// Shown when the project has no favicon, or the user picked a symbol.
    let symbolName: String
    let tone: AccentTone
    let prefersSymbol: Bool
}

extension ActivityProject {
    @MainActor
    init(workspace: Workspace) {
        self.init(
            name: workspace.name,
            directoryPath: workspace.directoryPath,
            symbolName: workspace.symbolName,
            tone: workspace.tone,
            prefersSymbol: workspace.prefersSymbol
        )
    }

    /// Nil for a service with no resolved project, which tags as a plain "Service".
    init?(service: DevService) {
        guard let project = service.project else { return nil }
        self.init(
            name: project.displayName,
            directoryPath: project.root,
            symbolName: service.symbolName,
            tone: service.tone,
            prefersSymbol: false
        )
    }
}

/// Recent things Overture did or noticed, newest first.
///
/// Bounded on purpose: this is a window on the session, not a log file. Large enough for the
/// Logs screen to cover a working session; the Overview card shows only the latest few.
@MainActor
@Observable
final class ActivityLog {
    private(set) var events: [ActivityEvent] = []
    private let limit: Int
    /// Told about every event recorded as an alert, which is how notifications are shown.
    /// One listener, set once at launch by `AlertNotifier`.
    var alertHandler: (@MainActor (ActivityEvent, AlertKind) -> Void)?

    init(limit: Int = 500) {
        self.limit = limit
    }

    func record(
        _ kind: ActivityEvent.Kind,
        _ message: String,
        about subject: ActivitySubject = .system,
        alert: AlertKind? = nil,
        at date: Date = Date()
    ) {
        let event = ActivityEvent(date: date, kind: kind, message: message, subject: subject)
        events.insert(event, at: 0)
        if events.count > limit {
            events.removeLast(events.count - limit)
        }
        if let alert {
            alertHandler?(event, alert)
        }
    }

    func clear() {
        events.removeAll()
    }
}
