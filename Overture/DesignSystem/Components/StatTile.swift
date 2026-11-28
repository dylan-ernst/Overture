import SwiftUI

/// One headline number with a caption, used across the overview.
struct StatTile: View {
    let value: String
    let caption: String
    let symbolName: String
    var tone: AccentTone = .blue

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                HStack(spacing: Theme.Spacing.small) {
                    ServiceIconTile(symbolName: symbolName, tone: tone, size: 22)
                    Spacer(minLength: 0)
                }

                Text(value)
                    .font(Theme.Typography.cardValue)
                    .contentTransition(.numericText())
                    .animation(Theme.Motion.standard, value: value)

                Text(caption)
                    .font(Theme.Typography.cardCaption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
