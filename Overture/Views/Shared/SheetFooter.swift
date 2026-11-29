import SwiftUI

/// The bottom of every editor sheet: what went wrong, why saving is not available yet, and
/// Cancel on Escape and the primary action on Return.
struct SheetFooter: View {
    /// A failure from the last attempt, in red.
    let errorMessage: String?
    /// What is still missing, said quietly, so a disabled button is never unexplained.
    let quietNote: String?
    let primaryTitle: String
    let isPrimaryEnabled: Bool
    let onCancel: () -> Void
    let onPrimary: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            if let errorMessage {
                Label(errorMessage, systemImage: "xmark.octagon")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(Color(tone: .red))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if let quietNote {
                    Text(quietNote)
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button(primaryTitle, action: onPrimary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isPrimaryEnabled)
            }
        }
        .padding(.horizontal, Theme.Spacing.section)
        .padding(.bottom, Theme.Spacing.large)
    }
}
