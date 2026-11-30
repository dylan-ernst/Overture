import SwiftUI

/// A tiny line of recent readings, oldest on the left. Fewer than two readings draw flat,
/// since one point is not a trend.
struct Sparkline: View {
    let values: [Double]
    /// The top of the scale never drops below this, so 0.1% of noise on an idle server
    /// stays a ripple instead of filling the box. Matches the units of `values`.
    var minimumCeiling: Double = 0.5
    var tone: AccentTone = .green

    var body: some View {
        SparklineShape(values: values, ceiling: max(values.max() ?? 0, minimumCeiling))
            .stroke(
                Color(tone: tone),
                style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
            )
            .accessibilityHidden(true)
    }
}

private struct SparklineShape: Shape {
    let values: [Double]
    let ceiling: Double

    func path(in rect: CGRect) -> Path {
        // Inset by half the stroke so a reading at zero or at the ceiling is not clipped.
        let box = rect.insetBy(dx: 0, dy: 0.6)
        var path = Path()

        guard values.count >= 2, ceiling > 0 else {
            let y = values.first.map { point(for: $0, at: 0, in: box).y } ?? box.maxY
            path.move(to: CGPoint(x: box.minX, y: y))
            path.addLine(to: CGPoint(x: box.maxX, y: y))
            return path
        }

        let step = box.width / CGFloat(values.count - 1)
        for (index, value) in values.enumerated() {
            let next = point(for: value, at: CGFloat(index) * step, in: box)
            if index == 0 { path.move(to: next) } else { path.addLine(to: next) }
        }
        return path
    }

    private func point(for value: Double, at x: CGFloat, in box: CGRect) -> CGPoint {
        let fraction = ceiling > 0 ? min(max(value / ceiling, 0), 1) : 0
        return CGPoint(x: box.minX + x, y: box.maxY - CGFloat(fraction) * box.height)
    }
}
