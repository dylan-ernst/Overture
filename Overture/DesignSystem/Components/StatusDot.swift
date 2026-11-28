import SwiftUI

/// Color coded status indicator. Running services glow softly, stopped ones sit flat.
struct StatusDot: View {
    let tone: AccentTone
    var isActive: Bool = true

    var body: some View {
        Circle()
            .fill(Color(tone: tone).opacity(isActive ? 1 : 0.35))
            .frame(width: Theme.Size.statusDot, height: Theme.Size.statusDot)
            .overlay {
                Circle()
                    .stroke(Color(tone: tone).opacity(isActive ? 0.25 : 0), lineWidth: 3)
                    .scaleEffect(1.6)
            }
            .animation(Theme.Motion.standard, value: isActive)
            .accessibilityHidden(true)
    }
}
