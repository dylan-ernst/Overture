import SwiftUI

/// Panel background used by every card in the main window.
struct Card<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    var title: String?
    var systemImage: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            if let title {
                HStack(spacing: Theme.Spacing.tight) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    Text(title.uppercased())
                        .font(Theme.Typography.sectionTitle)
                        .kerning(0.6)
                }
                .foregroundStyle(.secondary)
            }

            content
        }
        .padding(Theme.Spacing.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .fill(Theme.Surface.card(colorScheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.Surface.cardStroke(colorScheme), lineWidth: 1)
        }
    }
}
