import SwiftUI

/// One project's card: a header that folds it away, and its services below.
struct PopoverGroupCard: View {
    let group: ServiceGroup
    let isCollapsed: Bool
    let onToggle: () -> Void
    let row: (ServiceGroupRow) -> PopoverServiceRow

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHoveringHeader = false

    var body: some View {
        VStack(spacing: 0) {
            header

            if !group.rows.isEmpty {
                RevealLayout(fraction: isCollapsed ? 0 : 1) {
                    rows
                }
                .clipped()
                .opacity(isCollapsed ? 0 : 1)
                .allowsHitTesting(!isCollapsed)
                .accessibilityHidden(isCollapsed)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.large - 2, style: .continuous)
                .fill(Theme.Surface.card(colorScheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.large - 2, style: .continuous)
                .strokeBorder(Theme.Surface.cardStroke(colorScheme), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large - 2, style: .continuous))
    }

    private var rows: some View {
        VStack(spacing: 0) {
            Divider()
                .padding(.horizontal, Theme.Spacing.small)

            VStack(spacing: 0) {
                ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Divider()
                            .padding(.horizontal, Theme.Spacing.small)
                    }
                    row(item)
                }
            }
            .padding(.vertical, Theme.Spacing.tight)
        }
    }

    @ViewBuilder
    private var groupIcon: some View {
        if let image = group.faviconURL.flatMap({ FaviconCache.shared.image(at: $0) }) {
            FaviconImage(image: image, size: 18)
        } else {
            Image(systemName: group.symbolName)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(group.tone.map { Color(tone: $0) } ?? Color.secondary)
        }
    }

    private var header: some View {
        Button(action: onToggle) {
            HStack(spacing: Theme.Spacing.medium) {
                groupIcon
                    .frame(width: 20)

                Text(group.title)
                    .font(Theme.Typography.groupTitle)
                    .lineLimit(1)

                Text(countText)
                    .font(Theme.Typography.groupCount)
                    .foregroundStyle(.secondary)

                Spacer(minLength: Theme.Spacing.small)

                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
            }
            .padding(.horizontal, Theme.Spacing.medium + 2)
            .padding(.vertical, Theme.Spacing.small + 3)
            .background(Color.primary.opacity(isHoveringHeader ? 0.04 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHoveringHeader = $0 }
        .animation(Theme.Motion.standard, value: isHoveringHeader)
        .help(isCollapsed ? "Show \(group.title)'s services" : "Hide \(group.title)'s services")
        .accessibilityLabel("\(group.title), \(countText)")
        .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
    }

    private var countText: String {
        switch group.serviceCount {
        case 0: "No services yet"
        case 1: "1 service"
        default: "\(group.serviceCount) services"
        }
    }
}

/// Shows the top `fraction` of its content's natural height.
///
/// A `Layout` rather than an `if` or a `.frame(height:)`, because the popover's window is
/// sized from SwiftUI's layout. A normal animation lays out once, at the end state, and only
/// interpolates the drawing, so the window jumped to its final height on the first frame
/// while the cards were still drawn at the old one, and the content snapped into place
/// partway through (measured: 48pt in one frame, the header 30pt off). A `Layout` conforms
/// to `Animatable`, so the fraction is interpolated through layout itself: every frame lays
/// the popover out again, and its window follows the cards on the same curve.
struct RevealLayout: Layout {
    var fraction: CGFloat

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let natural = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: natural.width, height: natural.height * fraction)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        let width = ProposedViewSize(width: bounds.width, height: nil)
        let natural = content.sizeThatFits(width)
        // Pinned to the top at its full height, so rows are uncovered rather than squashed.
        content.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: natural.height)
        )
    }
}
