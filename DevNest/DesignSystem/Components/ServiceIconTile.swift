import SwiftUI

/// Rounded tile holding a service symbol, tinted by the detected framework.
struct ServiceIconTile: View {
    let symbolName: String
    let tone: AccentTone
    var size: CGFloat = Theme.Size.iconTile

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
            .fill(Color(tone: tone).opacity(0.16))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbolName)
                    .font(.system(size: size * 0.52, weight: .medium))
                    .foregroundStyle(Color(tone: tone))
            }
            .accessibilityHidden(true)
    }
}
