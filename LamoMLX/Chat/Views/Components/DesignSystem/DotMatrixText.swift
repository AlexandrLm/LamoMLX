import SwiftUI

/// Renders text as a grid of round dots.
///
/// The optional assemble animation gathers dots from a loose cloud into the
/// final wordmark. Reduce Motion shows the finished mark immediately.
struct DotMatrixText: View {
    let text: String
    var dotSize: CGFloat = 4
    var spacing: CGFloat = 3
    var color: Color = LAMColor.textPrimary
    var animates = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: Double = 1
    @State private var hasAppeared = false

    var body: some View {
        let layout = DotMatrixFont.layout(
            text,
            dotSize: dotSize,
            spacing: spacing
        )

        Canvas { context, _ in
            for (index, dot) in layout.dots.enumerated() {
                let local = localProgress(for: dot)
                let eased = 1 - pow(1 - local, 3)
                let scatter = scatterOffset(
                    for: index,
                    distance: max(layout.size.width, layout.size.height) * 0.55
                )

                let diameter = dotSize
                let center = CGPoint(
                    x: dot.xPosition + diameter / 2 + scatter.width * (1 - eased),
                    y: dot.yPosition + diameter / 2 + scatter.height * (1 - eased)
                )
                let rect = CGRect(
                    x: center.x - diameter / 2,
                    y: center.y - diameter / 2,
                    width: diameter,
                    height: diameter
                )

                context.fill(
                    Path(ellipseIn: rect),
                    with: .color(color.opacity(0.08 + 0.92 * eased))
                )
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .accessibilityElement()
        .accessibilityLabel(Text(text))
        .onAppear {
            guard animates, !hasAppeared else {
                progress = 1
                return
            }
            hasAppeared = true

            guard !reduceMotion else {
                progress = 1
                return
            }

            progress = 0
            withAnimation(.easeOut(duration: 0.85)) {
                progress = 1
            }
        }
    }

    private func localProgress(for dot: DotMatrixLayout.Dot) -> Double {
        let window = max(0.001, 1 - dot.delay)
        return min(1, max(0, (progress - dot.delay) / window))
    }

    private func scatterOffset(for index: Int, distance: CGFloat) -> CGSize {
        let angle = Double(index) * 2.399_963_229_728_653
        let wobble = 0.55 + 0.45 * abs(sin(Double(index) * 12.9898))
        let radius = distance * wobble
        return CGSize(
            width: CGFloat(cos(angle)) * radius,
            height: CGFloat(sin(angle)) * radius
        )
    }
}
