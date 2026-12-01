import SwiftUI

/// One line under a workspace service saying what Overture last did with it: running and
/// since when, stopped, or how and why it ended. A failure carries the last line the
/// service printed, which is usually the reason.
struct ServiceRunStatus: View {
    let state: ServiceRunner.State

    var body: some View {
        HStack(spacing: Theme.Spacing.tight + 1) {
            StatusDot(tone: tone, isActive: state.isActive)
            text
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(isFailure ? Color(tone: .red) : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .help(helpText)
    }

    @ViewBuilder
    private var text: some View {
        switch state {
        case .running(let pid, let startedAt):
            // `.relative` keeps counting on its own, with no timer in the view.
            Text("Running for \(startedAt, style: .relative)  ·  pid \(String(pid))")
        case .stopping(let pid, _):
            Text("Stopping  ·  pid \(String(pid))")
        case .stopped(let date):
            Text("Stopped at \(date, style: .time)")
        case .exited(let exit, let date, let lastOutput):
            Text(exitSummary(exit, at: date, lastOutput: lastOutput))
        case .failedToStart(let message):
            Text("Could not start. \(message)")
        case .waiting(let names):
            Text("Waiting for \(names)")
        case .skipped(let reason):
            Text("Not started. \(reason)")
        }
    }

    private func exitSummary(_ exit: ServiceExit, at date: Date, lastOutput: String) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let how: String
        switch exit {
        case .exited(code: 0): how = "Finished at \(time)"
        case .exited(let code): how = "Exited with code \(code) at \(time)"
        case .signalled(let signal): how = "Ended by signal \(signal) at \(time)"
        }
        guard let last = lastOutput.split(separator: "\n").last else { return how }
        return "\(how): \(last)"
    }

    private var tone: AccentTone {
        switch state {
        case .running: .green
        case .stopping: .orange
        case .stopped: .gray
        case .exited(let exit, _, _): exit.succeeded ? .gray : .red
        case .failedToStart: .red
        case .waiting, .skipped: .orange
        }
    }

    private var isFailure: Bool { tone == .red }

    /// The full last output on hover, since the line itself is truncated to one row.
    private var helpText: String {
        switch state {
        case .exited(_, _, let lastOutput) where !lastOutput.isEmpty:
            "Last output:\n\(lastOutput)\n\nFull logs arrive with the Logs screen."
        case .failedToStart(let message), .skipped(let message):
            message
        case .waiting(let names):
            "Starts once \(names) \(names.contains(" and ") ? "are" : "is") ready: its port is listening, or it has launched if it has no port."
        default:
            ""
        }
    }
}
