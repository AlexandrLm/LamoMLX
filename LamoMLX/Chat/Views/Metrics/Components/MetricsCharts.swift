import SwiftUI

// MARK: - Dot chart

/// Column chart in the brand's dot vocabulary: a faint LED matrix with lit
/// dots up to each column's value and a bright cap on top.
///
/// Drawn by one `Canvas` into a handful of paths — no view per dot — and
/// redrawn only when its inputs change, at most at the sampler's 2 Hz. There
/// is deliberately no implicit animation: interpolating a matrix between two
/// readings would cost frames for no extra information.
struct MetricsDotChart: View {
    enum Source: Equatable {
        /// Memory over the timeline window; columns are time buckets.
        case timeline(MetricsTimeline)
        /// One column per value, newest on the right.
        case series([Double])
    }

    let source: Source
    var tint: Color = LAMColor.accent
    /// Draws the newest column dimmer: a reading still in progress.
    var lastIsLive = false
    /// Dashed reference line, such as the average, in data units.
    var reference: Double?

    static let dot: CGFloat = 3
    static let gap: CGFloat = 2.2
    /// Headroom above the tallest column, so the peak never touches the top.
    static let headroom = 1.15

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let pitch = Self.dot + Self.gap
        let columns = max(Int((size.width + Self.gap) / pitch), 1)
        let rows = max(Int((size.height + Self.gap) / pitch), 1)
        let values = columnValues(count: columns)
        let present = values.compactMap { $0 }.filter { $0 > 0 }
        let ceiling = max((present.max() ?? 0) * Self.headroom, .ulpOfOne)
        let floor = scaleFloor(present)

        let gridWidth = CGFloat(columns) * pitch - Self.gap
        let gridHeight = CGFloat(rows) * pitch - Self.gap
        // Right-aligned: the newest reading sits flush with the panel edge.
        let originX = size.width - gridWidth
        let originY = size.height - gridHeight

        var empty = Path()
        var stems = Path()
        var caps = Path()
        var liveStems = Path()
        var liveCaps = Path()

        for column in 0..<columns {
            let lit = litRows(values[column], floor: floor, ceiling: ceiling, rows: rows)
            let isLive = lastIsLive && column == columns - 1
            let x = originX + CGFloat(column) * pitch

            for row in 0..<rows {
                let y = originY + gridHeight - CGFloat(row + 1) * pitch + Self.gap
                let rect = CGRect(x: x, y: y, width: Self.dot, height: Self.dot)

                if row >= lit {
                    empty.addEllipse(in: rect)
                } else if row == lit - 1 {
                    if isLive { liveCaps.addEllipse(in: rect) } else { caps.addEllipse(in: rect) }
                } else {
                    if isLive { liveStems.addEllipse(in: rect) } else { stems.addEllipse(in: rect) }
                }
            }
        }

        context.fill(empty, with: .color(LAMColor.border))
        context.fill(stems, with: .color(tint.opacity(0.45)))
        context.fill(caps, with: .color(tint))
        context.fill(liveStems, with: .color(tint.opacity(0.2)))
        context.fill(liveCaps, with: .color(tint.opacity(0.6)))

        if let reference, reference > floor, reference < ceiling {
            let y = originY + gridHeight * (1 - CGFloat((reference - floor) / (ceiling - floor)))
            var line = Path()
            line.move(to: CGPoint(x: originX, y: y))
            line.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(
                line,
                with: .color(LAMColor.textSecondary.opacity(0.7)),
                style: StrokeStyle(lineWidth: 0.75, dash: [2, 2.5])
            )
        }
    }

    /// Exactly `count` entries; nil columns draw as empty cells.
    private func columnValues(count: Int) -> [Double?] {
        switch source {
        case .timeline(let timeline):
            return timeline.memoryBuckets(count: count).map { $0.map(Double.init) }
        case .series(let values):
            let visible = values.suffix(count).map { value -> Double? in
                value.isFinite ? max(value, 0) : nil
            }
            return Array(repeating: nil, count: count - visible.count) + visible
        }
    }

    /// Memory is drawn from zero: its absolute level is the point. Speeds of
    /// one model sit in a narrow band (say 31–42 tok/s), which a zero-based
    /// axis flattens into equal columns, so the series axis starts below the
    /// slowest answer instead.
    private func scaleFloor(_ values: [Double]) -> Double {
        switch source {
        case .timeline:
            return 0
        case .series:
            return (values.min() ?? 0) * 0.6
        }
    }

    /// Any positive value lights at least one dot, so a small reading never
    /// looks like a missing one.
    private func litRows(_ value: Double?, floor: Double, ceiling: Double, rows: Int) -> Int {
        guard let value, value > 0 else { return 0 }
        let span = max(ceiling - floor, .ulpOfOne)
        let scaled = Int(((value - floor) / span * Double(rows)).rounded())
        return min(max(scaled, 1), rows)
    }
}

// MARK: - Panel

/// A metric with its live chart: title row, prominent value, the chart and
/// one line of context. Same quiet well as `MetricTile`, so both sit in one
/// card without nesting borders.
struct MetricsChartPanel<Chart: View>: View {
    let title: String
    let icon: String
    let value: String
    var unit: String?
    var caption: String?
    var detail: String?
    var tint: Color = LAMColor.accent
    /// A non-color signal for a critical value, such as a warning triangle.
    var alertIcon: String?
    @ViewBuilder let chart: () -> Chart

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: icon)
                    .font(.system(.caption2, weight: .semibold))
                    .foregroundStyle(tint)

                Text(title)
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(0.6)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)

                if let alertIcon {
                    Image(systemName: alertIcon)
                        .font(.system(.caption2, weight: .bold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }

                Spacer(minLength: 4)

                if let caption {
                    Text(caption)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(.title3, design: .monospaced, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                if let unit {
                    Text(unit)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                }
            }
            .lamAnimation(.easeOut(duration: 0.25), value: value)

            chart()
                .frame(height: 40)
                .frame(maxWidth: .infinity)

            if let detail {
                Text(detail)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .lamPanel(cornerRadius: 10, border: nil)
        .accessibilityElement(children: .combine)
    }
}
