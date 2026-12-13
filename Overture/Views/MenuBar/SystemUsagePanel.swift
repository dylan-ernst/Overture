import SwiftUI

/// The whole machine's CPU and memory, one bar each, in the style of the storage bar in
/// System Settings: one colour in shades, and a label naming whatever the pointer is on.
struct SystemUsagePanel: View {
    let monitor: SystemUsageMonitor

    var body: some View {
        VStack(spacing: Theme.Usage.rowSpacing) {
            if let message = monitor.errorMessage {
                MenuBarNotice(symbolName: "exclamationmark.triangle.fill", tone: .orange, text: "This Mac's usage could not be read. \(message)")
            } else {
                UsageBarRow(title: "CPU", breakdown: monitor.cpu)
                UsageBarRow(title: "Memory", breakdown: monitor.memory)
            }
        }
        .padding(.horizontal, Theme.Spacing.medium - 2)
        .padding(.vertical, Theme.Spacing.small + 2)
        .cardSurface(cornerRadius: Theme.Radius.medium)
    }
}

/// A small square in the bar's colour at one shade, or an outline for the empty part.
struct UsageSwatch: View {
    let shade: Int?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        if let shade {
            shape
                .fill(Theme.Surface.usageTint(colorScheme).opacity(UsageBarLayout.opacity(forShade: shade)))
                .frame(width: Theme.Usage.swatch, height: Theme.Usage.swatch)
        } else {
            shape
                .strokeBorder(Color.secondary, lineWidth: 1)
                .frame(width: Theme.Usage.swatch, height: Theme.Usage.swatch)
        }
    }
}

/// Title, bar and headline number on one line. The label is laid over the whole row, so
/// it can be wider than the bar and still stay inside the popover.
private struct UsageBarRow: View {
    let title: String
    /// Nil until the first reading. CPU needs two, so it is a moment behind memory at launch.
    let breakdown: UsageBreakdown?

    @State private var hoveredID: String?
    @State private var tooltipSize: CGSize = .zero
    @State private var rowWidth: CGFloat = 0
    @State private var barWidth: CGFloat = 0

    private var hovered: UsageSegment? {
        breakdown?.segments.first { $0.id == hoveredID }
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Text(title)
                .font(Theme.Typography.usageTitle)
                .frame(width: Theme.Usage.titleColumn, alignment: .leading)

            FlatUsageBar(segments: breakdown?.segments ?? [], hoveredID: $hoveredID)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { barWidth = $0 }

            Text(breakdown?.summary ?? "Reading…")
                .font(Theme.Typography.usageSummary)
                .foregroundStyle(breakdown == nil ? .tertiary : .secondary)
                .lineLimit(1)
                .contentTransition(.numericText())
                .animation(Theme.Usage.valueAnimation, value: breakdown?.summary)
                .frame(width: Theme.Usage.summaryColumn, alignment: .trailing)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { rowWidth = $0 }
        .overlay(alignment: .topLeading) { tooltip }
        .zIndex(hoveredID == nil ? 0 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
    }

    @ViewBuilder
    private var tooltip: some View {
        if let hovered, let breakdown {
            UsageTooltip(segment: hovered)
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { tooltipSize = $0 }
                .offset(x: tooltipX(for: hovered, in: breakdown), y: -tooltipSize.height - Theme.Usage.tooltipGap)
                .transition(.opacity)
                .id(hovered.id)
                .allowsHitTesting(false)
        }
    }

    /// Centred over its segment, then held inside the row.
    private func tooltipX(for segment: UsageSegment, in breakdown: UsageBreakdown) -> CGFloat {
        let spans = UsageBarLayout.spans(for: breakdown.segments, width: barWidth)
        guard let index = breakdown.segments.firstIndex(of: segment), index < spans.count else { return 0 }
        let barOrigin = Theme.Usage.titleColumn + Theme.Spacing.small
        let centre = barOrigin + spans[index].mid
        let left = centre - tooltipSize.width / 2
        return min(max(0, left), max(0, rowWidth - tooltipSize.width))
    }

    private var accessibilityValue: String {
        guard let breakdown else { return "Reading" }
        let parts = breakdown.segments.map { "\($0.name) \($0.amount)" }
        return ([breakdown.summary] + parts).joined(separator: ", ")
    }
}

/// The bar: one rounded track, segments laid flush inside it with a hairline between them,
/// the way the storage bar in System Settings draws.
private struct FlatUsageBar: View {
    let segments: [UsageSegment]
    @Binding var hoveredID: String?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let spans = UsageBarLayout.spans(for: segments, width: proxy.size.width)
            let spanByID = Dictionary(zip(segments.map(\.id), spans), uniquingKeysWith: { first, _ in first })
            let tint = Theme.Surface.usageTint(colorScheme)

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Theme.Surface.usageTrackFill(colorScheme))
                ForEach(segments) { segment in
                    if let shade = segment.shade, let span = spanByID[segment.id], span.width > 0 {
                        Rectangle()
                            .fill(tint.opacity(UsageBarLayout.opacity(forShade: shade)))
                            .frame(width: max(0, span.width - trailingGap(after: segment)))
                            .offset(x: span.start)
                            .opacity(hoveredID != nil && hoveredID != segment.id ? Theme.Usage.unhoveredOpacity : 1)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Usage.barRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Usage.barRadius, style: .continuous)
                    .strokeBorder(Theme.Surface.cardStroke(colorScheme), lineWidth: 1)
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                let next: String? = switch phase {
                case .active(let point): UsageBarLayout.segment(at: point.x, spans: spans, segments: segments)?.id
                case .ended: nil
                }
                guard next != hoveredID else { return }
                withAnimation(Theme.Motion.standard) { hoveredID = next }
            }
            .animation(Theme.Usage.valueAnimation, value: segments)
        }
        .frame(height: Theme.Usage.barHeight)
    }

    /// A hairline after a segment that touches another coloured one, none at the bar's end.
    private func trailingGap(after segment: UsageSegment) -> CGFloat {
        guard let index = segments.firstIndex(of: segment), index + 1 < segments.count else { return 0 }
        let next = segments[index + 1]
        return next.shade != nil && next.fraction > 0 ? Theme.Usage.segmentGap : 0
    }
}

/// The label naming the hovered segment, drawn as one of the popover's cards.
private struct UsageTooltip: View {
    let segment: UsageSegment

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: Theme.Spacing.tight + 1) {
                UsageSwatch(shade: segment.shade)
                Text(segment.name)
                    .font(Theme.Typography.usageTooltipName)
                Text(segment.amount)
                    .font(Theme.Typography.usageTooltipAmount)
                    .foregroundStyle(.secondary)
            }
            Text(segment.explanation)
                .font(Theme.Typography.usageTooltipDetail)
                .foregroundStyle(.secondary)
        }
        .fixedSize()
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, Theme.Spacing.tight + 1)
        // Solid underneath, so the rows it covers do not show through the card fill.
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
        .cardSurface(cornerRadius: Theme.Radius.small)
    }
}

/// Where each segment sits along the bar. Kept apart from the views so it can be tested.
enum UsageBarLayout {
    struct Span: Equatable {
        let start: CGFloat
        let end: CGFloat

        var width: CGFloat { end - start }
        var mid: CGFloat { (start + end) / 2 }
    }

    /// One span per segment, in order, covering the whole width. A non-empty segment drawn
    /// in colour is never narrower than `minimum`, so a sliver can still be seen and
    /// hovered; the room for that comes out of the widest segment.
    static func spans(
        for segments: [UsageSegment],
        width: CGFloat,
        minimum: CGFloat = Theme.Usage.minimumSegment
    ) -> [Span] {
        guard width > 0, !segments.isEmpty else { return segments.map { _ in Span(start: 0, end: 0) } }

        let total = segments.reduce(0) { $0 + max(0, $1.fraction) }
        let scale = total > 1 ? 1 / total : 1
        var widths = segments.map { CGFloat(max(0, $0.fraction) * scale) * width }

        var borrowed: CGFloat = 0
        for index in widths.indices where segments[index].shade != nil && widths[index] > 0 && widths[index] < minimum {
            borrowed += minimum - widths[index]
            widths[index] = minimum
        }
        if borrowed > 0, let widest = widths.indices.max(by: { widths[$0] < widths[$1] }) {
            widths[widest] = max(0, widths[widest] - borrowed)
        }

        var spans: [Span] = []
        var x: CGFloat = 0
        for segmentWidth in widths {
            spans.append(Span(start: x, end: min(width, x + segmentWidth)))
            x += segmentWidth
        }
        return spans
    }

    /// The segment under a point, or nil past the ends.
    static func segment(at x: CGFloat, spans: [Span], segments: [UsageSegment]) -> UsageSegment? {
        guard let index = spans.firstIndex(where: { x >= $0.start && x < $0.end && $0.width > 0 }) else { return nil }
        return segments[index]
    }

    static func opacity(forShade shade: Int) -> Double {
        let shades = Theme.Usage.shadeOpacities
        return shades[min(max(0, shade), shades.count - 1)]
    }
}
