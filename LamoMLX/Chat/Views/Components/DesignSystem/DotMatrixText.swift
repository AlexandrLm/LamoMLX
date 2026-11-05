import SwiftUI

/// Renders text as a grid of round dots.
///
/// The assemble animation pulls dots from a loose cloud into the final mark
/// along a spiral. Everything that does not depend on time is precomputed in
/// `init`; the timeline ends on its own, so nothing ticks after the mark has
/// settled. Reduce Motion shows the finished mark immediately.
struct DotMatrixText: View {
    let text: String
    var dotSize: CGFloat = 4
    var spacing: CGFloat = 3
    var color: Color = LAMColor.textPrimary
    var animates = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate: Date?
    @State private var hasAppeared = false

    private let layout: DotMatrixLayout
    private let particles: [Particle]
    private let bleed: CGFloat

    private static let duration: TimeInterval = 1.8
    /// Share of the total timeline that a single dot spends travelling.
    private static let travelSpan = 0.5

    init(
        text: String,
        dotSize: CGFloat = 4,
        spacing: CGFloat = 3,
        color: Color = LAMColor.textPrimary,
        animates: Bool = false
    ) {
        self.init(
            text: text,
            layout: DotMatrixFont.layout(text, dotSize: dotSize, spacing: spacing),
            dotSize: dotSize,
            spacing: spacing,
            color: color,
            animates: animates
        )
    }

    /// Draws a prebuilt layout, for marks that are not spelled from the display
    /// face. `text` only names the shape for accessibility.
    init(
        text: String,
        layout: DotMatrixLayout,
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
        self.layout = layout

        let scatterRadius = max(layout.size.width, layout.size.height) * 0.55
        self.particles = Self.makeParticles(layout: layout, scatterRadius: scatterRadius)
        // The cloud starts outside the wordmark, so the canvas is drawn with a
        // transparent margin; otherwise its bounds clip the flying dots.
        self.bleed = scatterRadius + dotSize
    }

    var body: some View {
        let isAnimating = animates && !reduceMotion

        Group {
            if isAnimating, let startDate {
                TimelineView(
                    AssembleSchedule(start: startDate, duration: Self.duration)
                ) { context in
                    markCanvas(progress: progress(at: context.date, since: startDate))
                }
            } else {
                // Before the start the dots sit in the cloud; without
                // animation the mark is simply finished.
                markCanvas(progress: isAnimating ? 0 : 1)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .accessibilityElement()
        .accessibilityLabel(Text(text))
        .onAppear(perform: startAssembly)
        .onDisappear(perform: resetAssembly)
    }

    // MARK: Drawing

    /// Drawn larger than the visible frame: the dots fly in from outside.
    private func markCanvas(progress: Double) -> some View {
        Canvas { canvas, _ in
            let diameter = dotSize
            let shading = GraphicsContext.Shading.color(color)

            // Settled mark: one path, one fill, no per-dot math.
            if progress >= 1 {
                var path = Path()
                for particle in particles {
                    path.addEllipse(in: CGRect(
                        x: bleed + particle.x,
                        y: bleed + particle.y,
                        width: diameter,
                        height: diameter
                    ))
                }
                canvas.fill(path, with: shading)
                return
            }

            for particle in particles {
                let local = min(1, max(0, (progress - particle.start) / Self.travelSpan))
                let move = 1 - pow(1 - local, 4)          // easeOutQuart
                let pop = Self.easeOutBack(local)         // slight overshoot

                let remaining = 1 - move
                let angle = particle.angle + remaining * 1.1   // spiral
                let radius = particle.radius * remaining

                let scale = max(0, 0.55 + 0.45 * pop)
                let size = diameter * scale
                let centerX = bleed + particle.x + diameter / 2 + CGFloat(cos(angle)) * radius
                let centerY = bleed + particle.y + diameter / 2 + CGFloat(sin(angle)) * radius

                let rect = CGRect(
                    x: centerX - size / 2,
                    y: centerY - size / 2,
                    width: size,
                    height: size
                )
                let opacity = 0.08 + 0.92 * min(1, local * 1.6)

                canvas.fill(
                    Path(ellipseIn: rect),
                    with: .color(color.opacity(opacity))
                )
            }
        }
        .frame(
            width: layout.size.width + bleed * 2,
            height: layout.size.height + bleed * 2
        )
    }

    // MARK: Lifecycle

    private func startAssembly() {
        guard animates, !reduceMotion, !hasAppeared else { return }
        hasAppeared = true
        startDate = Date()
    }

    /// A new empty chat animates again instead of inheriting a finished mark.
    private func resetAssembly() {
        hasAppeared = false
        startDate = nil
    }

    private func progress(at date: Date, since start: Date) -> Double {
        min(1, max(0, date.timeIntervalSince(start) / Self.duration))
    }

    // MARK: Precomputed per-dot data

    private struct Particle {
        let x: CGFloat
        let y: CGFloat
        /// When this dot starts travelling, 0...(1 - travelSpan).
        let start: Double
        let radius: CGFloat
        let angle: Double
    }

    private static func makeParticles(
        layout: DotMatrixLayout,
        scatterRadius: CGFloat
    ) -> [Particle] {
        let maxDelay = max(layout.dots.map(\.delay).max() ?? 0, 0.001)
        let staggerSpan = 1 - travelSpan - 0.05

        return layout.dots.enumerated().map { index, dot in
            let noise = abs(sin(Double(index) * 12.9898))
            let wobble = 0.55 + 0.45 * noise
            // Left-to-right order from the layout, plus a little jitter so the
            // wave does not look mechanical.
            let start = (dot.delay / maxDelay) * staggerSpan + noise * 0.05

            return Particle(
                x: dot.xPosition,
                y: dot.yPosition,
                start: start,
                radius: scatterRadius * CGFloat(wobble),
                angle: Double(index) * 2.399_963_229_728_653
            )
        }
    }

    private static func easeOutBack(_ t: Double) -> Double {
        let c1 = 1.2
        let c3 = c1 + 1
        return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    }
}

/// Emits frames only while the assembly runs, then ends. After the last entry
/// `TimelineView` keeps showing the final frame and stops updating.
private struct AssembleSchedule: TimelineSchedule {
    let start: Date
    let duration: TimeInterval
    var step: TimeInterval = 1 / 60

    func entries(from startDate: Date, mode: Mode) -> AnySequence<Date> {
        let end = start.addingTimeInterval(duration)
        let first = max(startDate, start)
        let frames = max(0, Int(ceil(end.timeIntervalSince(first) / step)))

        return AnySequence(
            (0...frames).lazy.map { index in
                min(first.addingTimeInterval(Double(index) * step), end)
            }
        )
    }
}