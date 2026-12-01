import SwiftUI

/// An honest placeholder. It says what the section will do and which phase builds it,
/// rather than showing controls that are not wired to anything.
struct PlannedSectionView: View {
    let section: MainSection
    let chrome: SectionChrome

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader(section: section, subtitle: section.subtitle, chrome: chrome)
            placeholder
        }
    }

    private var placeholder: some View {
        VStack(spacing: Theme.Spacing.large) {
            ServiceIconTile(symbolName: section.symbolName, tone: .blue, size: 44)

            VStack(spacing: Theme.Spacing.small) {
                Text(section.title)
                    .font(.system(size: 17, weight: .semibold))

                if let phase = section.plannedPhase {
                    Text("Planned for phase \(phase)")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, Theme.Spacing.small)
                        .padding(.vertical, 3)
                        .background {
                            Capsule().fill(Color(tone: .blue).opacity(0.14))
                        }
                        .foregroundStyle(Color(tone: .blue))
                }

                Text(section.plannedSummary)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Theme.Spacing.section)
    }
}
