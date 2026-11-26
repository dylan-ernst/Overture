import SwiftUI

/// A small, quiet label for what a service is running on, used beside a row title that is
/// named after the project instead. Deliberately low contrast: it is supporting
/// information, and the project name is what the eye should land on first.
struct TechnologyTag: View {
    let name: String
    var tone: AccentTone = .gray

    var body: some View {
        Text(name.uppercased())
            .font(Theme.Typography.tag)
            .tracking(0.4)
            .foregroundStyle(Color(tone: tone))
            .padding(.horizontal, Theme.Spacing.tight + 1)
            .padding(.vertical, 1)
            .background {
                Capsule(style: .continuous)
                    .fill(Color(tone: tone).opacity(0.14))
            }
            .lineLimit(1)
            .fixedSize()
            .accessibilityHidden(true)
    }
}
