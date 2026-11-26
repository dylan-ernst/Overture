import SwiftUI

/// Small label and monospaced value pair, used in every row that reports resource usage.
struct MetricLabel: View {
    let symbolName: String
    let value: String
    var help: String?

    var body: some View {
        HStack(spacing: Theme.Spacing.tight) {
            Image(systemName: symbolName)
                .font(.system(size: 9, weight: .semibold))
            Text(value)
                .font(Theme.Typography.metric)
        }
        .foregroundStyle(.secondary)
        .help(help ?? "")
    }
}
