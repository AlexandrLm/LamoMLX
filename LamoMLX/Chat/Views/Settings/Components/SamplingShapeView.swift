import SwiftUI

/// One-line sketch of how the sampling settings shape the next-token pick:
/// a verdict on the left, a small histogram on the right. Retained candidates
/// are tinted, the cut tail is grey.
///
/// The bars are drawn by one `Canvas` without animation: the view redraws on
/// every slider tick, and a 24-view `HStack` with a spring per tick would be
/// the most expensive thing on the screen for a purely illustrative sketch.
struct SamplingShapeView: View {
    let temperature: Float
    let topP: Float
    let topK: Int

    var body: some View {
        let data = SamplingDistribution(temperature: temperature, topP: topP, topK: topK)

        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(data.title)
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text(
                    String(localized: "в выборке \(data.retainedCount) из \(data.candidateCount)")
                )
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .monospacedDigit()
                .lineLimit(1)
            }
            .layoutPriority(1)

            Spacer(minLength: 0)

            Histogram(bars: data.bars)
                .frame(maxWidth: 150)
                .frame(height: 22)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .lamPanel(cornerRadius: 10, fill: LAMColor.surfaceMuted.opacity(0.55), border: nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Форма выборки"))
        .accessibilityValue(
            String(localized: "\(data.title). \(data.retainedCount) из \(data.candidateCount) вариантов проходят фильтры.")
        )
    }
}

private struct Histogram: View {
    let bars: [SamplingDistribution.Bar]

    var body: some View {
        Canvas { context, size in
            guard !bars.isEmpty else { return }
            let gap: CGFloat = 2
            let width = max((size.width - gap * CGFloat(bars.count - 1)) / CGFloat(bars.count), 1)
            var kept = Path()
            var cut = Path()

            for (index, bar) in bars.enumerated() {
                let height = max(2, size.height * bar.fraction)
                let rect = CGRect(
                    x: CGFloat(index) * (width + gap),
                    y: size.height - height,
                    width: width,
                    height: height
                )
                let shape = Path(roundedRect: rect, cornerRadius: min(width / 2, 1.5))
                if bar.isRetained { kept.addPath(shape) } else { cut.addPath(shape) }
            }

            context.fill(cut, with: .color(LAMColor.textTertiary.opacity(0.35)))
            context.fill(kept, with: .color(LAMColor.accent))
        }
        .accessibilityHidden(true)
    }
}
