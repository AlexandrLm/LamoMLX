import SwiftUI

/// The candidate distribution drawn in dots: one column per candidate token,
/// as tall as its probability. Kept candidates glow, the cut tail fades.
/// Illustrative, from `SamplingDistribution`, not a readout of the model.
struct SamplingDotHistogram: View {
    let distribution: SamplingDistribution

    private static let rows = 7
    private static let dot: CGFloat = 2.4
    private static let gap: CGFloat = 1.5

    var body: some View {
        let pitch = Self.dot + Self.gap
        let width = CGFloat(distribution.bars.count) * pitch - Self.gap
        let height = CGFloat(Self.rows) * pitch - Self.gap

        Canvas { canvas, size in
            var kept = Path()
            var cut = Path()

            for (column, bar) in distribution.bars.enumerated() {
                let filled = max(1, Int((bar.fraction * CGFloat(Self.rows)).rounded()))
                for row in 0..<filled {
                    let rect = CGRect(
                        x: CGFloat(column) * pitch,
                        y: size.height - CGFloat(row + 1) * pitch + Self.gap,
                        width: Self.dot,
                        height: Self.dot
                    )
                    if bar.isRetained { kept.addEllipse(in: rect) } else { cut.addEllipse(in: rect) }
                }
            }

            canvas.fill(cut, with: .color(LAMColor.textTertiary.opacity(0.6)))
            canvas.fill(kept, with: .color(LAMColor.accent))
        }
        .frame(width: width, height: height)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Форма выборки"))
        .accessibilityValue(
            String(
                localized:
                    "\(distribution.title). \(distribution.retainedCount) из \(distribution.candidateCount) вариантов проходят фильтры."
            )
        )
    }
}
