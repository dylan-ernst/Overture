import SwiftUI

/// One headline number on the overview: a small tinted icon and label above the value.
struct StatTile: View {
    let label: String
    let value: String
    let symbolName: String
    var tone: AccentTone = .blue
    var help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: symbolName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(tone: tone))
                    .accessibilityHidden(true)
                Text(label)
                    .font(Theme.Typography.statLabel)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(value)
                .font(Theme.Typography.statValue)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.numericText())
                .animation(Theme.Motion.standard, value: value)
        }
        .padding(.horizontal, Theme.Overview.cardPadding + 1)
        .padding(.vertical, Theme.Overview.cardPadding - 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: Theme.Overview.cardRadius)
        .help(help ?? "")
        .accessibilityElement(children: .combine)
    }
}
