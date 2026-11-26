import SwiftUI

/// One confirmation dialog definition, attached wherever a service can be stopped, so the
/// wording and the destructive styling cannot drift between the dropdown and the window.
struct TerminationConfirmation: ViewModifier {
    let actions: ServiceActions

    func body(content: Content) -> some View {
        content.confirmationDialog(
            title,
            isPresented: Binding(
                get: { actions.pendingTermination != nil },
                set: { if !$0 { actions.pendingTermination = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let service = actions.pendingTermination {
                Button("Stop \(service.displayName)", role: .destructive) {
                    Task { await actions.terminate(service) }
                }
            }
            Button("Cancel", role: .cancel) { actions.pendingTermination = nil }
        } message: {
            if let service = actions.pendingTermination {
                Text("DevNest sends a normal quit request first, the same as closing it in Terminal. Unsaved work in that process could still be lost.\n\nProcess: \(service.processName) (PID \(service.pid))")
            }
        }
    }

    private var title: String {
        guard let service = actions.pendingTermination else { return "Stop service" }
        return "Stop \(service.displayName) on port \(service.port)?"
    }
}

extension View {
    func terminationConfirmation(_ actions: ServiceActions) -> some View {
        modifier(TerminationConfirmation(actions: actions))
    }
}
