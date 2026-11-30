import SwiftUI

/// Lays the overview's service cards out in one to three columns, chosen from the width.
///
/// Card `i` goes in column `i % columns`, so with every card folded the grid reads as plain
/// rows, left to right. Each column stacks on its own: a card that opens pushes down only
/// the cards below it in its column, and never stretches the card beside it to match.
/// Because this is a `Layout`, a card that animates its height (through `RevealLayout`) is
/// laid out again on every frame, and the cards below follow it on the same curve.
struct ServiceCardGrid: Layout {
    var minimumColumnWidth: CGFloat = Theme.Overview.minimumColumnWidth
    var maximumColumns: Int = Theme.Overview.maximumColumns
    var spacing: CGFloat = Theme.Overview.gridSpacing

    /// How many columns of at least `minimum` fit in `width`, between 1 and `maximum`.
    nonisolated static func columnCount(
        for width: CGFloat,
        minimum: CGFloat,
        spacing: CGFloat,
        maximum: Int
    ) -> Int {
        guard width.isFinite, width > 0, minimum > 0, maximum > 1 else { return 1 }
        let fitting = Int(((width + spacing) / (minimum + spacing)).rounded(.down))
        return min(max(fitting, 1), maximum)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimumColumnWidth
        return arrange(width: width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, arrangement.frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        let columns = Self.columnCount(
            for: width,
            minimum: minimumColumnWidth,
            spacing: spacing,
            maximum: maximumColumns
        )
        let columnWidth = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        var nextY = Array(repeating: CGFloat(0), count: columns)
        var frames: [CGRect] = []
        frames.reserveCapacity(subviews.count)

        for (index, subview) in subviews.enumerated() {
            let column = index % columns
            let height = subview.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
            let x = CGFloat(column) * (columnWidth + spacing)
            frames.append(CGRect(x: x, y: nextY[column], width: columnWidth, height: height))
            nextY[column] += height + spacing
        }

        let tallest = nextY.max() ?? 0
        let height = subviews.isEmpty ? 0 : max(0, tallest - spacing)
        return (frames, CGSize(width: width, height: height))
    }
}
