import SwiftUI

/// Renders text as a grid of round dots.
///
/// The assemble animation has three beats:
///
/// 1. **Vortex.** The dots start as a loose, slowly turning cloud around the
///    mark. One after another, left to right, they are drawn into it along
///    spirals, leaving short trails.
/// 2. **Landing.** Each dot grows from a small, dim seed and overshoots a
///    little as it arrives.
/// 3. **Pulse.** When the mark has formed, a wave of enlarged dots runs through
///    it from left to right.
///
/// Everything that does not depend on time is precomputed in `init`; the
/// timeline ends on its own, so nothing ticks after the mark has settled.
/// Reduce Motion shows the finished mark immediately.
struct DotMatrixText: View {
    let text: String
    var dotSize: CGFloat = 4
    var spacing: CGFloat = 3
    var color: Color = LAMColor.textPrimary
    var animates = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate: Date?

    private let layout: DotMatrixLayout
    private let particles: [Particle]
    private let bleed: CGFloat

    // MARK: Timing

    private static let duration: TimeInterval = 2.4
    /// Share of the timeline that a single dot spends travelling.
    private static let travelSpan = 0.42
    /// The pulse wave runs between these timeline positions, after the last
    /// dot has landed and before the mark is declared settled.
    private static let pulseStart = 0.6
    private static let pulseEnd = 0.97

    // MARK: Motion

    /// Turn, in radians, that the cloud has not yet unwound when a dot starts.
    private static let swirl = 1.7
    /// Extra slow rotation of the cloud while it waits.
    private static let drift = 1.2
    /// How far behind the dot its ghosts are, in share of its own travel.
    private static let trailStep = 0.05
    private static let trailCount = 3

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

        let cloudRadius = max(layout.size.width, layout.size.height) * 0.6
        self.particles = Self.makeParticles(
            layout: layout,
            dotSize: dotSize,
            cloudRadius: cloudRadius
        )
        // The cloud starts outside the wordmark, so the canvas is drawn with a
        // transparent margin; otherwise its bounds clip the flying dots. A
        // static mark never leaves its frame and skips the oversized canvas.
        self.bleed = animates ? cloudRadius * 1.1 + dotSize * 2 : 0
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
        let markWidth = layout.size.width
        let markHeight = layout.size.height

        return Canvas { canvas, _ in
            let diameter = dotSize
            let center = CGPoint(x: bleed + markWidth / 2, y: bleed + markHeight / 2)

            // Settled mark: one path, one fill, no per-dot math.
            if progress >= 1 {
                var path = Path()
                for particle in particles {
                    let x = center.x + particle.home.dx
                    let y = center.y + particle.home.dy
                    path.addEllipse(in: CGRect(
                        x: x - diameter / 2,
                        y: y - diameter / 2,
                        width: diameter,
                        height: diameter
                    ))
                }
                canvas.fill(path, with: .color(color))
                return
            }

            let pulse = pulseWave(progress: progress, width: markWidth)

            for particle in particles {
                let local = min(1, max(0, (progress - particle.start) / Self.travelSpan))
                let move = Self.easeOutExpo(local)
                let pop = Self.easeOutBack(local)

                var size = diameter * max(0, 0.5 + 0.5 * pop)
                // The wave enlarges the dots it passes, then lets go of them.
                size *= 1 + 0.5 * pulse.bump(at: particle.home.dx)

                let opacity = 0.08 + 0.92 * min(1, local * 1.6)

                // Trails: faint copies a little earlier along the same path,
                // only while the dot is actually moving.
                if local > 0.02, local < 0.92 {
                    for step in 1...Self.trailCount {
                        let ghostLocal = max(0, local - Self.trailStep * Double(step))
                        let ghostPoint = position(
                            of: particle,
                            move: Self.easeOutExpo(ghostLocal),
                            progress: progress,
                            center: center
                        )
                        let ghostSize = size * (1 - 0.2 * Double(step))
                        let ghostOpacity = opacity * 0.34 / Double(step)
                        canvas.fill(
                            Path(ellipseIn: CGRect(
                                x: ghostPoint.x - ghostSize / 2,
                                y: ghostPoint.y - ghostSize / 2,
                                width: ghostSize,
                                height: ghostSize
                            )),
                            with: .color(color.opacity(ghostOpacity))
                        )
                    }
                }

                let point = position(
                    of: particle,
                    move: move,
                    progress: progress,
                    center: center
                )
                canvas.fill(
                    Path(ellipseIn: CGRect(
                        x: point.x - size / 2,
                        y: point.y - size / 2,
                        width: size,
                        height: size
                    )),
                    with: .color(color.opacity(opacity))
                )
            }
        }
        .frame(
            width: markWidth + bleed * 2,
            height: markHeight + bleed * 2
        )
    }

    /// Where a dot is at the given travel. The cloud and the mark are blended
    /// and the result is turned around the mark's centre by an angle that
    /// shrinks to zero on arrival, so every path is a spiral into the mark.
    private func position(
        of particle: Particle,
        move: Double,
        progress: Double,
        center: CGPoint
    ) -> CGPoint {
        let remaining = 1 - move
        let dx = particle.cloud.dx + (particle.home.dx - particle.cloud.dx) * move
        let dy = particle.cloud.dy + (particle.home.dy - particle.cloud.dy) * move

        let angle = (Self.swirl + Self.drift * progress) * remaining
        let cosine = CGFloat(cos(angle))
        let sine = CGFloat(sin(angle))

        return CGPoint(
            x: center.x + dx * cosine - dy * sine,
            y: center.y + dx * sine + dy * cosine
        )
    }

    // MARK: Pulse

    /// A wave that runs through the finished mark from left to right.
    private struct Pulse {
        let centerX: CGFloat
        let sigma: CGFloat
        let isActive: Bool

        func bump(at x: CGFloat) -> Double {
            guard isActive else { return 0 }
            let distance = (x - centerX) / sigma
            return exp(-Double(distance * distance))
        }
    }

    private func pulseWave(progress: Double, width: CGFloat) -> Pulse {
        let span = (progress - Self.pulseStart) / (Self.pulseEnd - Self.pulseStart)
        guard span > 0, span < 1 else {
            return Pulse(centerX: 0, sigma: 1, isActive: false)
        }

        let sigma = max(width * 0.12, dotSize * 3)
        // Smoothstep, so the wave gathers speed and slows down again.
        let eased = span * span * (3 - 2 * span)
        // It starts and ends outside the mark, so the dots never jump.
        let reach = width / 2 + sigma * 3
        return Pulse(
            centerX: -reach + CGFloat(eased) * reach * 2,
            sigma: sigma,
            isActive: true
        )
    }

    // MARK: Lifecycle

    private func startAssembly() {
        guard animates, !reduceMotion, startDate == nil else { return }
        startDate = Date()
    }

    /// A new empty chat animates again instead of inheriting a finished mark.
    private func resetAssembly() {
        startDate = nil
    }

    private func progress(at date: Date, since start: Date) -> Double {
        min(1, max(0, date.timeIntervalSince(start) / Self.duration))
    }

    // MARK: Precomputed per-dot data

    private struct Particle {
        /// Final position of the dot centre, relative to the mark's centre.
        let home: CGVector
        /// Position in the cloud, relative to the mark's centre.
        let cloud: CGVector
        /// When this dot starts travelling.
        let start: Double
    }

    private static func makeParticles(
        layout: DotMatrixLayout,
        dotSize: CGFloat,
        cloudRadius: CGFloat
    ) -> [Particle] {
        let maxDelay = max(layout.dots.map(\.delay).max() ?? 0, 0.001)
        // Leave room after the last landing for the pulse.
        let staggerSpan = 1 - travelSpan - 0.25
        let halfWidth = layout.size.width / 2
        let halfHeight = layout.size.height / 2

        return layout.dots.enumerated().map { index, dot in
            let noise = abs(sin(Double(index) * 12.9898))
            // The golden angle spreads the dots evenly around the cloud.
            let angle = Double(index) * 2.399_963_229_728_653
            let radius = cloudRadius * CGFloat(0.62 + 0.38 * noise)

            return Particle(
                home: CGVector(
                    dx: dot.xPosition + dotSize / 2 - halfWidth,
                    dy: dot.yPosition + dotSize / 2 - halfHeight
                ),
                // A flattened ring: the mark is wide, not tall.
                cloud: CGVector(
                    dx: CGFloat(cos(angle)) * radius,
                    dy: CGFloat(sin(angle)) * radius * 0.7
                ),
                // Left-to-right order from the layout, plus a little jitter so
                // the wave does not look mechanical.
                start: (dot.delay / maxDelay) * staggerSpan + noise * 0.05
            )
        }
    }

    // MARK: Easing

    /// Fast departure, long settle. Rescaled so that it reaches exactly 1.
    private static func easeOutExpo(_ t: Double) -> Double {
        let raw = 1 - pow(2, -9 * t)
        return raw / (1 - pow(2, -9))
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