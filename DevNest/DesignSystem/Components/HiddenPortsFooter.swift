import SwiftUI

/// States what the relevance filter held back, with a one click reveal.
///
/// Shared by every screen that shows a filtered list, so the sentence and the count are
/// written once and cannot drift apart between the overview and the ports screen.
struct HiddenPortsFooter: View {
    let count: Int
    let onShow: () -> Void

    var body: some View {
        if count > 0 {
            HStack(spacing: Theme.Spacing.tight) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 9))

                Text("\(count) background \(count == 1 ? "port" : "ports") hidden")

                Button("Show", action: onShow)
                    .buttonStyle(.link)

                Spacer()
            }
            .font(Theme.Typography.rowSubtitle)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Spacing.medium)
            .padding(.vertical, Theme.Spacing.small)
            .background(.bar)
        }
    }
}
