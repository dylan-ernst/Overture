import SwiftUI

/// What sits in the menu bar. A count only appears when something is actually running,
/// so an idle machine shows a quiet single glyph.
struct MenuBarLabel: View {
    let viewModel: MenuBarViewModel

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: viewModel.conflicts.isEmpty ? "shippingbox" : "exclamationmark.triangle.fill")

            if viewModel.showsCount, viewModel.totalServiceCount > 0 {
                Text("\(viewModel.totalServiceCount)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
            }
        }
        .accessibilityLabel("DevNest, \(viewModel.totalServiceCount) services running")
    }
}
