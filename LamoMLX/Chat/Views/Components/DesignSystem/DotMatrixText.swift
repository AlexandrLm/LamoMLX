import SwiftUI

/// Renders text as a grid of round dots.
///
/// The optional assemble animation gathers dots from a loose cloud into the
/// final wordmark. Progress is driven by time through `TimelineView`, because
/// `Canvas` does not interpolate `@State` on its own. Reduce Motion shows the
/// finished mark immediately.
struct DotMatrixText: View {
    let text: String
    var dotSize: CGFloat = 4
    var spacing: CGFloat = 3
    var color: Color = LAMColor.textPrimary
    var animates = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate: Date?
    @State private var isAssembling = false
    @State private var hasAppeared = false

    /// Computed once per view value instead of on every animation frame.
    private let layout: DotMatrixLayout

    private static let assembleDuration: TimeInterval = 0.9

    init(
        text: String,
        dotSize: CGFloat = 4,
        spacing: CGFloat = 3,
        color: Color = LAMColor.textPrimary,
        animates: Bool = false
    ) {
        self.text = text
        self.dotSize = dotSize
        self.spacing = spacing
        self.color = color
        self.animates = animates
        self.layout = DotMatrixFont.layout(text, dotSize: dotSize, spacing: spacing)
    }

    var body: some View {
        let scatterRadius = max(layout.size.width, layout.size.height) * 0.55
        // The cloud starts outside the wordmark, so the canvas is drawn with a
        // transparent margin; otherwise its bounds clip the flying dots.
        let bleed = scatterRadius + dotSize

        TimelineView(.animation(minimumInterval: 1 / 60, paused: !isAssembling)) { context in
            Canvas { canvas, _ in
                let progress = progress(at: context.date)

                for (index, dot) in layout.dots.enumerated() {
                    let local = localProgress(for: dot, progress: progress)
                    let eased = 1 - pow(1 - local, 3)
                    let scatter = scatterOffset(for: index, distance: scatterRadius)

                    let diameter = dotSize
                    let center = CGPoint(
                        x: bleed + dot.xPosition + diameter / 2 + scatter.width * (1 - eased),
                        y: bleed + dot.yPosition + diameter / 2 + scatter.height * (1 - eased)
                    )
                    let rect = CGRect(
                        x: center.x - diameter / 2,
                        y: center.y - diameter / 2,
                        width: diameter,
                        height: diameter
                    )

                    canvas.fill(
                        Path(ellipseIn: rect),
                        with: .color(color.opacity(0.08 + 0.92 * eased))
                    )
                }
            }
            .frame(
                width: layout.size.width + bleed * 2,
                height: layout.size.height + bleed * 2
            )
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .accessibilityElement()
        .accessibilityLabel(Text(text))
        .onAppear(perform: startAssembly)
        .task(id: isAssembling) {
            guard isAssembling else { return }
            try? await Task.sleep(for: .seconds(Self.assembleDuration))
            isAssembling = false
        }
    }

    private func startAssembly() {
        guard animates, !reduceMotion, !hasAppeared else { return }
        hasAppeared = true
        startDate = Date()
        isAssembling = true
    }

    private func progress(at date: Date) -> Double {
        guard animates, !reduceMotion else { return 1 }
        guard let startDate else { return 0 }
        let elapsed = date.timeIntervalSince(startDate) / Self.assembleDuration
        return min(max(elapsed, 0), 1)
    }

    private func localProgress(for dot: DotMatrixLayout.Dot, progress: Double) -> Double {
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
