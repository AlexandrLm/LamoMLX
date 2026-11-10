import SwiftUI

/// The brand's progress instrument: a row of dot cells instead of a
/// continuous track. Segments share the row, so memory, cache and single
/// values all use the same vocabulary.
struct LAMDotMeter: View {
    struct Segment: Equatable {
        var fraction: Double
        var color: Color
    }

    let segments: [Segment]
    var dotDiameter: CGFloat = 3.4
    var dotSpacing: CGFloat = 3.2
    var label: String?

    init(
        segments: [Segment],
        dotDiameter: CGFloat = 3.4,
        dotSpacing: CGFloat = 3.2,
        label: String? = nil
    ) {
        self.segments = segments
        self.dotDiameter = dotDiameter
        self.dotSpacing = dotSpacing
        self.label = label
    }

    init(
        value: Double,
        tint: Color = LAMColor.accent,
        dotDiameter: CGFloat = 3.4,
        dotSpacing: CGFloat = 3.2,
        label: String? = nil
    ) {
        self.init(
            segments: [Segment(fraction: value, color: tint)],
            dotDiameter: dotDiameter,
            dotSpacing: dotSpacing,
            label: label
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let cellCount = max(
                1,
                Int((proxy.size.width + dotSpacing) / (dotDiameter + dotSpacing))
            )
            let resolved = normalizedSegments

            HStack(spacing: dotSpacing) {
                ForEach(0..<cellCount, id: \.self) { index in
                    Circle()
                        .fill(
                            color(
                                at: (Double(index) + 0.5) / Double(cellCount),
                                in: resolved
                            )
                        )
                        .frame(width: dotDiameter, height: dotDiameter)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: dotDiameter + 4)
        .animation(.easeOut(duration: 0.3), value: segments)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label ?? String(localized: "Заполнение")))
        .accessibilityValue(
            Text(
                filledFraction,
                format: .percent.precision(.fractionLength(0)))
        )
    }

    private var filledFraction: Double {
        min(1, normalizedSegments.reduce(0) { $0 + $1.fraction })
    }

    private var normalizedSegments: [Segment] {
        var remaining = 1.0
        return segments.map { segment in
            let raw = segment.fraction.isFinite ? segment.fraction : 0
            let fraction = min(max(raw, 0), remaining)
            remaining -= fraction
            return Segment(fraction: fraction, color: segment.color)
        }
    }

    private func color(at position: Double, in segments: [Segment]) -> Color {
        var cumulative = 0.0
        for segment in segments {
            cumulative += segment.fraction
            if position < cumulative { return segment.color }
        }
        return LAMColor.border
    }
}
import SwiftUI

/// Single-value gauge built from `LAMDotMeter`.
struct LAMProgressBar: View {
    let value: Double
    var tint: Color = LAMColor.accent
    var label: String?

    var body: some View {
        let fraction = min(max(value.isFinite ? value : 0, 0), 1)

        LAMDotMeter(value: fraction, tint: tint, label: label)
    }
}
