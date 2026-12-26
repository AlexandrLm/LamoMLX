import SwiftUI

/// The brand's progress instrument: a row of dot cells instead of a
/// continuous track. Segments share the row, so memory, cache and single
/// values all use the same vocabulary. With several `rows` it is a board that
/// fills column by column: the main figure of a screen.
///
/// Each segment is one `Shape` (a single path), not a view per dot, and its
/// bounds are animatable: a change fills or drains the row dot by dot.
struct LAMDotMeter: View {
    struct Segment: Equatable {
        var fraction: Double
        var color: Color
    }

    let segments: [Segment]
    var dotDiameter: CGFloat = 3.4
    var dotSpacing: CGFloat = 3.2
    var rows = 1
    var label: String?

    init(
        segments: [Segment],
        dotDiameter: CGFloat = 3.4,
        dotSpacing: CGFloat = 3.2,
        rows: Int = 1,
        label: String? = nil
    ) {
        self.segments = segments
        self.rows = max(1, rows)
        self.dotDiameter = dotDiameter
        self.dotSpacing = dotSpacing
        self.label = label
    }

    init(
        value: Double,
        tint: Color = LAMColor.accent,
        dotDiameter: CGFloat = 3.4,
        dotSpacing: CGFloat = 3.2,
        rows: Int = 1,
        label: String? = nil
    ) {
        self.init(
            segments: [Segment(fraction: value, color: tint)],
            dotDiameter: dotDiameter,
            dotSpacing: dotSpacing,
            rows: rows,
            label: label
        )
    }

    var body: some View {
        let ranges = Self.ranges(of: segments)
        let filled = ranges.last?.upperBound ?? 0

        ZStack {
            // Empty cells first; filled segments are disjoint and sit on top.
            dots(from: filled, to: 1).fill(LAMColor.border)

            ForEach(ranges.indices, id: \.self) { index in
                dots(from: ranges[index].lowerBound, to: ranges[index].upperBound)
                    .fill(segments[index].color)
            }
        }
        .frame(height: CGFloat(rows) * (dotDiameter + dotSpacing) - dotSpacing + 4)
        .lamAnimation(LAMMotion.fade, value: segments)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label ?? String(localized: "Заполнение")))
        .accessibilityValue(
            Text(filled, format: .percent.precision(.fractionLength(0)))
        )
    }

    private func dots(from start: Double, to end: Double) -> DotBoard {
        DotBoard(start: start, end: end, diameter: dotDiameter, spacing: dotSpacing, rows: rows)
    }

    /// Consecutive ranges on `0...1`, one per segment. Non-finite and negative
    /// fractions count as empty; the total is capped at a full row.
    private static func ranges(of segments: [Segment]) -> [ClosedRange<Double>] {
        var cursor = 0.0
        return segments.map { segment in
            let raw = segment.fraction.isFinite ? segment.fraction : 0
            let fraction = min(max(raw, 0), 1 - cursor)
            defer { cursor += fraction }
            return cursor...(cursor + fraction)
        }
    }
}

/// Dots whose cell centre falls in `start..<end` of a board that has as many
/// columns as the width allows, from edge to edge. Cells are counted down a
/// column and then to the right.
/// `nonisolated`: SwiftUI evaluates shape paths off the main actor.
private nonisolated struct DotBoard: Shape {
    var start: Double
    var end: Double
    let diameter: CGFloat
    let spacing: CGFloat
    let rows: Int

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(start, end) }
        set {
            start = newValue.first
            end = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let columns = max(1, Int((rect.width + spacing) / (diameter + spacing)))
        let count = columns * rows
        // What is left of the width goes between the columns.
        let pitch = columns > 1 ? (rect.width - diameter) / CGFloat(columns - 1) : 0
        let height = CGFloat(rows) * (diameter + spacing) - spacing
        let top = rect.midY - height / 2

        // Index range whose centre `(i + 0.5) / count` lies in `start..<end`.
        let first = max(0, Int((start * Double(count) - 0.5).rounded(.up)))
        let last = min(count, Int((end * Double(count) - 0.5).rounded(.up)))

        var path = Path()
        guard first < last else { return path }
        for index in first..<last {
            path.addEllipse(in: CGRect(
                x: rect.minX + CGFloat(index / rows) * pitch,
                y: top + CGFloat(index % rows) * (diameter + spacing),
                width: diameter,
                height: diameter
            ))
        }
        return path
    }
}

/// Single-value gauge built from `LAMDotMeter`. The meter itself clamps
/// non-finite and out-of-range values.
struct LAMProgressBar: View {
    let value: Double
    var tint: Color = LAMColor.accent
    var label: String?

    var body: some View {
        LAMDotMeter(value: value, tint: tint, label: label)
    }
}
