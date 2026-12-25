import SwiftUI

/// Empty transcript: the `lam` mark on a clean background and a few ways to
/// begin under it.
///
/// On appear the mark gathers itself: scattered dots fade in around it, light
/// up signal green, travel to their places left to right and settle white;
/// then the signal dot pops. Nothing stays behind but the mark, and the
/// timeline pauses afterwards, so a resting screen does not redraw.
struct ConversationEmptyView: View {
    var isLoadingModel = false
    let onDraft: (String) -> Void
    let onNewNotebook: () -> Void

    @State private var startersHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 16) {
            EmptyMark(isLoadingModel: isLoadingModel)
            ConversationStarters(onDraft: onDraft, onNewNotebook: onNewNotebook)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { startersHeight = $0 }
        }
        // The transcript's top and bottom padding are outside this view, so
        // it fills exactly the visible area above the composer. With the
        // keyboard or a large text there is less room than the view needs,
        // and the page scrolls.
        .containerRelativeFrame(.vertical, alignment: .bottom) { [startersHeight] length, _ in
            max(length - 36, startersHeight + 16 + EmptyMark.minHeight)
        }
    }
}

private struct EmptyMark: View {
    let isLoadingModel: Bool

    static let minHeight: CGFloat = 120

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate: Date?
    @State private var isSettled = false

    var body: some View {
        GeometryReader { proxy in
            let scene = EmptyMarkScene(size: proxy.size)

            TimelineView(.animation(minimumInterval: 1 / 60, paused: startDate == nil)) { context in
                let time = elapsed(at: context.date)

                ZStack(alignment: .topLeading) {
                    Canvas { canvas, _ in
                        scene.draw(in: &canvas, time: time)
                    }

                    if time >= EmptyMarkScene.assemblyEnd {
                        LAMSignalDot(
                            diameter: EmptyMarkScene.dotSize * 1.5,
                            pulses: isLoadingModel
                        )
                        .position(scene.signalCenter)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.minHeight)
        .task {
            guard !reduceMotion else {
                isSettled = true
                return
            }
            isSettled = false
            startDate = .now
            try? await Task.sleep(for: .seconds(EmptyMarkScene.totalDuration))
            guard !Task.isCancelled else { return }
            startDate = nil
            isSettled = true
        }
        .onDisappear {
            startDate = nil
            isSettled = false
        }
        // The logo is decoration. VoiceOver reads one clear element instead of a
        // scatter of dots.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Чат пуст. Напишите сообщение, чтобы начать."))
    }

    /// Seconds into the intro. Before it starts the mark is not drawn yet;
    /// once it is over (or with Reduce Motion) the final frame is shown.
    private func elapsed(at date: Date) -> TimeInterval {
        if let startDate { return date.timeIntervalSince(startDate) }
        return isSettled ? .infinity : -1
    }
}

// MARK: - Scene

/// Geometry and drawing of the empty-chat mark for one view size. Built once
/// per layout; every frame only interpolates the travelling dots.
private struct EmptyMarkScene {
    static let dotSize: CGFloat = 5
    static let spacing: CGFloat = 4.4
    /// Size of a scattered dot before it leaves.
    static let seedDot: CGFloat = 1.8

    /// The scattered dots fade in over `appear` seconds; then each dot of the
    /// mark leaves within `departSpread` seconds, ordered left to right, and
    /// travels for `travel` seconds.
    static let appear: TimeInterval = 0.4
    static let departSpread: TimeInterval = 0.6
    static let travel: TimeInterval = 0.85
    static let assemblyEnd: TimeInterval = appear + departSpread + 0.08 + travel
    static let totalDuration: TimeInterval = assemblyEnd + 0.1

    private struct MarkDot {
        let target: CGPoint
        let source: CGPoint
        let control: CGPoint
        /// When the scattered dot shows up, 0...appear.
        let birth: TimeInterval
        let delay: TimeInterval
    }

    let signalCenter: CGPoint
    private let marks: [MarkDot]
    private let markPath: Path

    init(size: CGSize) {
        let layout = DotMatrixLayout.wordmark(dotSize: Self.dotSize, spacing: Self.spacing)
        let half = Self.dotSize / 2

        // Optical centre: the mark sits a little above the middle.
        let origin = CGPoint(
            x: ((size.width - layout.size.width) / 2).rounded(),
            y: ((size.height - layout.size.height) / 2 - 24).rounded()
        )
        let markCenter = CGPoint(
            x: origin.x + layout.size.width / 2,
            y: origin.y + layout.size.height / 2
        )
        signalCenter = CGPoint(x: origin.x + half, y: origin.y + half)

        let targets = layout.dots.map {
            CGPoint(x: origin.x + $0.xPosition + half, y: origin.y + $0.yPosition + half)
        }

        var markPath = Path()
        for target in targets {
            markPath.addEllipse(in: Self.circle(at: target, diameter: Self.dotSize))
        }
        self.markPath = markPath

        // Every letter dot starts somewhere in a ring around the mark, kept
        // inside the view.
        var random = SeededRandom(seed: 0x1A4D)
        let minX = targets.map(\.x).min() ?? 0
        let spanX = max((targets.map(\.x).max() ?? 1) - minX, 1)
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 12)

        marks = targets.map { target in
            let angle = CGFloat.random(in: 0..<(2 * .pi), using: &random)
            let radius = CGFloat.random(in: 80...210, using: &random)
            let source = CGPoint(
                x: min(max(markCenter.x + cos(angle) * radius, bounds.minX), bounds.maxX),
                y: min(max(markCenter.y + sin(angle) * radius * 0.8, bounds.minY), bounds.maxY)
            )
            // A slight sideways bow, so the paths swirl instead of shooting.
            let mid = CGPoint(x: (source.x + target.x) / 2, y: (source.y + target.y) / 2)
            let bend = CGFloat.random(in: -0.35...0.35, using: &random)
            let control = CGPoint(
                x: mid.x - (target.y - source.y) * bend,
                y: mid.y + (target.x - source.x) * bend
            )
            let order = Double((target.x - minX) / spanX)
            let birth = Double.random(in: 0...(Self.appear * 0.7), using: &random)
            let delay = Self.appear + order * Self.departSpread + .random(in: 0...0.08, using: &random)
            return MarkDot(target: target, source: source, control: control, birth: birth, delay: delay)
        }
    }

    // MARK: Drawing

    func draw(in canvas: inout GraphicsContext, time: TimeInterval) {
        guard time >= 0 else { return }

        if time >= Self.assemblyEnd {
            canvas.fill(markPath, with: .color(LAMColor.textPrimary))
            return
        }

        for mark in marks {
            drawTravelling(mark, in: &canvas, time: time)
        }
    }

    private func drawTravelling(_ mark: MarkDot, in canvas: inout GraphicsContext, time: TimeInterval) {
        let progress = (time - mark.delay) / Self.travel

        // Waiting: the dot fades in where it was scattered, then glows green
        // a moment before it leaves.
        guard progress > 0 else {
            let presence = min(max((time - mark.birth) / 0.25, 0), 1)
            guard presence > 0 else { return }
            let glow = max(0, 1 + progress * 4)
            let rect = Self.circle(at: mark.source, diameter: Self.seedDot * (1 + glow))
            canvas.fill(Path(ellipseIn: rect), with: .color(LAMColor.textPrimary.opacity(0.35 * presence * (1 - glow))))
            canvas.fill(Path(ellipseIn: rect), with: .color(LAMColor.accent.opacity(0.8 * presence * glow)))
            return
        }

        guard progress < 1 else {
            canvas.fill(
                Path(ellipseIn: Self.circle(at: mark.target, diameter: Self.dotSize)),
                with: .color(LAMColor.textPrimary)
            )
            return
        }

        // Short trail behind the head.
        for ghost in 1...2 {
            let lag = Self.easeInOut(max(0, progress - Double(ghost) * 0.07))
            let point = point(on: mark, at: lag)
            let diameter = Self.mix(Self.seedDot, Self.dotSize * 0.7, lag)
            canvas.fill(
                Path(ellipseIn: Self.circle(at: point, diameter: diameter)),
                with: .color(LAMColor.accent.opacity(0.22 / Double(ghost)))
            )
        }

        let eased = Self.easeInOut(progress)
        // A little overshoot as the dot lands.
        let landing = max(0, (progress - 0.78) / 0.22)
        let swell = 1 + 0.35 * sin(.pi * landing)
        let diameter = Self.mix(Self.seedDot * 1.6, Self.dotSize, eased) * swell
        let rect = Self.circle(at: point(on: mark, at: eased), diameter: diameter)

        // Green in flight, white on arrival.
        let whiten = pow(eased, 3)
        canvas.fill(Path(ellipseIn: rect), with: .color(LAMColor.accent.opacity(1 - whiten)))
        canvas.fill(Path(ellipseIn: rect), with: .color(LAMColor.textPrimary.opacity(whiten)))
    }

    // MARK: Math

    private func point(on mark: MarkDot, at t: Double) -> CGPoint {
        let t = CGFloat(t)
        let u = 1 - t
        return CGPoint(
            x: u * u * mark.source.x + 2 * u * t * mark.control.x + t * t * mark.target.x,
            y: u * u * mark.source.y + 2 * u * t * mark.control.y + t * t * mark.target.y
        )
    }

    private static func circle(at center: CGPoint, diameter: CGFloat) -> CGRect {
        CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    }

    private static func mix(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat {
        a + (b - a) * CGFloat(t)
    }

    private static func easeInOut(_ t: Double) -> Double {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }
}

/// Deterministic generator, so the gathering paths are the same every time
/// and do not jump when the layout is rebuilt mid-animation.
private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        // SplitMix64.
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
