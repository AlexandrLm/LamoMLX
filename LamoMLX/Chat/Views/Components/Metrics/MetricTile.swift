import SwiftUI

/// A single prominent number with a short explanation. Lives inside the
/// overview card as a quiet well, so it reads as one panel instead of a card
/// nested in another card.
struct MetricTile: View {
    let title: String
    let value: String
    let icon: String
    var unit: String?
    var detail: String?
    var tint: Color = LAMColor.accent
    var progress: Double?
    /// Recent readings, oldest first. A compact sparkline sits in the value
    /// row so a trend costs no extra height.
    var trend: [Double] = []
    /// A non-color signal for a critical value, such as a warning triangle.
    var valueAccessoryIcon: String?
    /// Spoken value for the combined accessibility element.
    var accessibilityValueText: String?

    var body: some View {
        tile
            .accessibilityElement(children: .combine)
            .modifier(TileAccessibilityValue(text: accessibilityValueText))
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 7) {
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
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 2)

                if let valueAccessoryIcon {
                    Image(systemName: valueAccessoryIcon)
                        .font(.system(.caption2, weight: .bold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
            }

            HStack(alignment: .center, spacing: 4) {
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

                Spacer(minLength: 4)

                if trend.count >= 2 {
                    MetricsSparkline(values: trend, tint: tint)
                        .frame(width: 46, height: 16)
                }
            }

            if let progress {
                LAMProgressBar(
                    value: min(max(progress, 0), 1),
                    tint: tint
                )
            }

            if let detail {
                Text(detail)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(
            maxWidth: .infinity,
            minHeight: 92,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .animation(.easeOut(duration: 0.25), value: value)
    }
}

// MARK: - Sparkline

/// Decode-speed trend in the brand's thin line vocabulary. It carries no
/// labels: the value beside it is the current reading, and the shape only
/// answers whether recent answers got slower or faster.
private struct MetricsSparkline: View {
    let values: [Double]
    var tint: Color = LAMColor.accent

    var body: some View {
        GeometryReader { proxy in
            let points = points(in: proxy.size)

            if let last = points.last {
                if points.count > 1 {
                    Path { path in
                        path.move(to: points[0])
                        for point in points.dropFirst() {
                            path.addLine(to: point)
                        }
                    }
                    .stroke(
                        tint,
                        style: StrokeStyle(
                            lineWidth: 1.25,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                }

                Circle()
                    .fill(tint)
                    .frame(width: 3, height: 3)
                    .position(last)
            }
        }
        .accessibilityHidden(true)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        let recent = Array(values.suffix(10)).filter { $0.isFinite }
        guard !recent.isEmpty else { return [] }

        let minimum = recent.min() ?? 0
        let span = max((recent.max() ?? 0) - minimum, 0.0001)
        let step = recent.count > 1 ? size.width / CGFloat(recent.count - 1) : 0
        let usableHeight = max(size.height - 4, 1)

        return recent.enumerated().map { index, value in
            CGPoint(
                x: CGFloat(index) * step,
                y: size.height - 2 - CGFloat((value - minimum) / span) * usableHeight
            )
        }
    }
}

private struct TileAccessibilityValue: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text {
            content.accessibilityValue(Text(text))
        } else {
            content
        }
    }
}
