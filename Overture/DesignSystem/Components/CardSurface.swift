import SwiftUI

/// The card fill and hairline border, for overview panels that lay out their own content.
private struct CardSurface: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.Surface.card(colorScheme))
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.Surface.cardStroke(colorScheme), lineWidth: 1)
            }
    }
}

extension View {
    func cardSurface(cornerRadius: CGFloat) -> some View {
        modifier(CardSurface(cornerRadius: cornerRadius))
    }
}
