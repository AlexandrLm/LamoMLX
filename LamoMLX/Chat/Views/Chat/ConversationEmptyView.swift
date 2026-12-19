import SwiftUI

/// Empty transcript: one dot matrix that holds both the field and the `lam`
/// mark. The field is laid on the wordmark's own grid, so the letters read as
/// lit pixels of the same display, and it thins out around the letters so the
/// two never interleave.
///
/// On appear the mark is gathered from the field: scattered grid dots light
/// up, travel to their places left to right and settle white; then the signal
/// dot pops, `i am ai` prints itself under the mark like an LED ticker — the
/// name read as a sentence, its `i`s dotted in signal green — and one ring
/// runs out across the field. The timeline pauses afterwards, so
/// a resting screen does not redraw.
struct ConversationEmptyView: View {
    var willLoadModel = false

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
                            pulses: willLoadModel
                        )
                        .position(scene.signalCenter)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        // The transcript's top and bottom padding are outside this view, so
        // the matrix fills exactly the visible area above the composer.
        .containerRelativeFrame(.vertical) { length, _ in
            max(length - 36, 360)
        }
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
        // Точечное поле и логотип — декор. VoiceOver читает один понятный
        // элемент вместо россыпи точек.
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

/// Geometry and drawing of the empty-chat matrix for one view size. Built
/// once per layout; every frame only interpolates the travelling dots.
private struct EmptyMarkScene {
    static let dotSize: CGFloat = 5
    static let spacing: CGFloat = 4.4
    static let cell = dotSize + spacing
    /// Field dots sit on every second cell of the wordmark grid.
    static let fieldPitch = cell * 2
    static let fieldDot: CGFloat = 1.6

    /// Each dot of the mark leaves within `departSpread` seconds, ordered left
    /// to right, and travels for `travel` seconds.
    static let departSpread: TimeInterval = 0.6
    static let travel: TimeInterval = 0.85
    static let assemblyEnd: TimeInterval = departSpread + 0.08 + travel
    /// The tagline prints left to right once the mark has formed; each dot
    /// flashes signal green and cools to grey over `taglineCool` seconds.
    static let taglineStart: TimeInterval = assemblyEnd + 0.15
    static let taglineScan: TimeInterval = 0.9
    static let taglineCool: TimeInterval = 0.4
    /// The ring leaves while the tagline is still printing.
    static let waveStart: TimeInterval = taglineStart + 0.35
    static let waveDuration: TimeInterval = 1.6
    static let totalDuration: TimeInterval = max(
        waveStart + waveDuration,
        taglineStart + taglineScan + taglineCool
    )
    /// `i am ai` is set at half the wordmark's scale: the same letters, the
    /// same proportions, and almost exactly the mark's width.
    static let taglineCell = cell / 2
    static let taglineDot = dotSize / 2

    private struct MarkDot {
        let target: CGPoint
        let source: CGPoint
        let control: CGPoint
        let delay: TimeInterval
    }

    private struct FieldDot {
        let point: CGPoint
        /// Distance from the mark centre, for the wave.
        let distance: CGFloat
        let alpha: Double
    }

    private static let alphaSteps = 8
    /// Brightest a resting field dot gets, next to the clearing.
    private static let maxFieldAlpha = 0.46

    let markRect: CGRect
    let markCenter: CGPoint
    let signalCenter: CGPoint
    private let marks: [MarkDot]
    /// Tagline dot centres with their place in the print order, 0...1.
    private let taglineDots: [(center: CGPoint, order: Double)]
    private let taglinePath: Path
    /// The signal dots over the two `i`s, in print order.
    private let tittles: [(center: CGPoint, order: Double)]
    private let field: [FieldDot]
    /// Resting field dots, grouped by opacity step: a handful of fills.
    private let fieldPaths: [Path]
    private let markPath: Path
    private let reach: CGFloat

    init(size: CGSize) {
        let layout = DotMatrixLayout.wordmark(dotSize: Self.dotSize, spacing: Self.spacing)
        let half = Self.dotSize / 2

        // Optical centre: the mark sits a little above the middle.
        let origin = CGPoint(
            x: ((size.width - layout.size.width) / 2).rounded(),
            y: ((size.height - layout.size.height) / 2 - 34).rounded()
        )
        markRect = CGRect(origin: origin, size: layout.size)
        markCenter = CGPoint(x: markRect.midX, y: markRect.midY)
        signalCenter = CGPoint(x: origin.x + half, y: origin.y + half)
        reach = max(max(size.width, size.height) * 0.5, 1)

        let targets = layout.dots.map {
            CGPoint(x: origin.x + $0.xPosition + half, y: origin.y + $0.yPosition + half)
        }
        // The signal dot is part of the mark too: the field clears around it.
        let markPoints = targets + [signalCenter]

        // `i am ai`, centred under the mark and snapped to its half-cell grid.
        let tagCell = Self.taglineCell
        let tagDot = Self.taglineDot
        let phrase = DotMatrixLayout.iAmAI(dotSize: tagDot, spacing: tagCell - tagDot)
        let rawX = markCenter.x - phrase.letters.size.width / 2
        let snappedX = origin.x + ((rawX - origin.x) / tagCell).rounded() * tagCell
        let tagOrigin = CGPoint(x: snappedX, y: markRect.maxY + 20)
        let tagRect = CGRect(origin: tagOrigin, size: phrase.letters.size)
        let tagSpan = max(phrase.letters.size.width, 1)

        var taglinePath = Path()
        taglineDots = phrase.letters.dots.map { dot in
            let center = CGPoint(
                x: tagOrigin.x + dot.xPosition + tagDot / 2,
                y: tagOrigin.y + dot.yPosition + tagDot / 2
            )
            taglinePath.addEllipse(in: Self.circle(at: center, diameter: tagDot))
            return (center, Double(dot.xPosition / tagSpan))
        }
        self.taglinePath = taglinePath
        tittles = phrase.tittles.map { cell in
            let center = CGPoint(x: tagOrigin.x + cell.x + tagDot / 2, y: tagOrigin.y + cell.y + tagDot / 2)
            return (center, Double(cell.x / tagSpan))
        }

        var markPath = Path()
        for target in targets {
            markPath.addEllipse(in: Self.circle(at: target, diameter: Self.dotSize))
        }
        self.markPath = markPath

        // The field grid is anchored on the `l` column and the signal row, so
        // it shares columns and rows with the letters.
        let pitch = Self.fieldPitch
        let startX = signalCenter.x - (signalCenter.x / pitch).rounded(.down) * pitch
        let startY = signalCenter.y - (signalCenter.y / pitch).rounded(.down) * pitch

        var field: [FieldDot] = []
        var paths = Array(repeating: Path(), count: Self.alphaSteps)
        var y = startY
        while y < size.height {
            var x = startX
            while x < size.width {
                let point = CGPoint(x: x, y: y)
                let distance = hypot(x - markCenter.x, y - markCenter.y)
                let linear = max(0, 1 - distance / reach)
                let nearestMark = markPoints.reduce(CGFloat.infinity) {
                    min($0, hypot($1.x - x, $1.y - y))
                }
                let nearest = min(nearestMark, Self.distance(from: point, to: tagRect))
                // Clear space around the letters, then a bright core that
                // runs out into a long quiet tail.
                let clearing = Self.smoothstep(Self.cell * 1.2, Self.cell * 3.4, nearest)
                let alpha = (0.06 + 0.40 * pow(linear, 1.6)) * clearing

                if alpha > 0.012 {
                    field.append(FieldDot(point: point, distance: distance, alpha: alpha))
                    let step = min(Self.alphaSteps - 1, Int(alpha / Self.maxFieldAlpha * Double(Self.alphaSteps)))
                    paths[step].addEllipse(in: Self.circle(at: point, diameter: Self.fieldDot))
                }
                x += pitch
            }
            y += pitch
        }
        self.field = field
        fieldPaths = paths

        // Every letter dot starts on a field dot scattered around the mark.
        var random = SeededRandom(seed: 0x1A4D)
        var candidates = field
            .filter { $0.distance > 70 && $0.distance < 220 }
            .map(\.point)
        candidates.shuffle(using: &random)

        let minX = targets.map(\.x).min() ?? 0
        let spanX = max((targets.map(\.x).max() ?? 1) - minX, 1)

        marks = targets.enumerated().map { index, target in
            let source = index < candidates.count
                ? candidates[index]
                : CGPoint(
                    x: target.x + .random(in: -120...120, using: &random),
                    y: target.y + .random(in: -120...120, using: &random)
                )
            // A slight sideways bow, so the paths swirl instead of shooting.
            let mid = CGPoint(x: (source.x + target.x) / 2, y: (source.y + target.y) / 2)
            let bend = CGFloat.random(in: -0.35...0.35, using: &random)
            let control = CGPoint(
                x: mid.x - (target.y - source.y) * bend,
                y: mid.y + (target.x - source.x) * bend
            )
            let order = Double((target.x - minX) / spanX)
            let delay = order * Self.departSpread + .random(in: 0...0.08, using: &random)
            return MarkDot(target: target, source: source, control: control, delay: delay)
        }
    }

    // MARK: Drawing

    func draw(in canvas: inout GraphicsContext, time: TimeInterval) {
        for step in fieldPaths.indices {
            let alpha = (Double(step) + 0.5) / Double(Self.alphaSteps) * Self.maxFieldAlpha
            canvas.fill(fieldPaths[step], with: .color(LAMColor.textPrimary.opacity(alpha)))
        }

        guard time >= 0 else { return }

        if time >= Self.assemblyEnd {
            canvas.fill(markPath, with: .color(LAMColor.textPrimary))
            drawTagline(in: &canvas, time: time - Self.taglineStart)
            drawWave(in: &canvas, time: time - Self.waveStart)
            return
        }

        for mark in marks {
            drawTravelling(mark, in: &canvas, time: time)
        }
    }

    private func drawTravelling(_ mark: MarkDot, in canvas: inout GraphicsContext, time: TimeInterval) {
        let progress = (time - mark.delay) / Self.travel

        // Waiting: the source dot glows a moment before it leaves.
        guard progress > 0 else {
            let glow = max(0, 1 + progress * 4)
            if glow > 0 {
                canvas.fill(
                    Path(ellipseIn: Self.circle(at: mark.source, diameter: Self.fieldDot * (1 + glow))),
                    with: .color(LAMColor.accent.opacity(0.6 * glow))
                )
            }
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
            let diameter = Self.mix(Self.fieldDot, Self.dotSize * 0.7, lag)
            canvas.fill(
                Path(ellipseIn: Self.circle(at: point, diameter: diameter)),
                with: .color(LAMColor.accent.opacity(0.22 / Double(ghost)))
            )
        }

        let eased = Self.easeInOut(progress)
        // A little overshoot as the dot lands.
        let landing = max(0, (progress - 0.78) / 0.22)
        let swell = 1 + 0.35 * sin(.pi * landing)
        let diameter = Self.mix(Self.fieldDot * 1.6, Self.dotSize, eased) * swell
        let rect = Self.circle(at: point(on: mark, at: eased), diameter: diameter)

        // Green in flight, white on arrival.
        let whiten = pow(eased, 3)
        canvas.fill(Path(ellipseIn: rect), with: .color(LAMColor.accent.opacity(1 - whiten)))
        canvas.fill(Path(ellipseIn: rect), with: .color(LAMColor.textPrimary.opacity(whiten)))
    }

    /// Prints `i am ai` left to right: each dot flashes signal green as the
    /// cursor passes and cools to grey, so a green band runs along the line.
    /// The dots over the `i`s pop in larger and stay green.
    private func drawTagline(in canvas: inout GraphicsContext, time: TimeInterval) {
        let rest = LAMColor.textSecondary
        let tittleSize = Self.taglineDot * 1.5

        guard time < Self.taglineScan + Self.taglineCool else {
            canvas.fill(taglinePath, with: .color(rest))
            for tittle in tittles {
                canvas.fill(
                    Path(ellipseIn: Self.circle(at: tittle.center, diameter: tittleSize)),
                    with: .color(LAMColor.accent)
                )
            }
            return
        }
        guard time > 0 else { return }

        for dot in taglineDots {
            let age = time - dot.order * Self.taglineScan
            guard age > 0 else { continue }
            let cooling = min(age / Self.taglineCool, 1)
            let heat = 1 - cooling
            let rect = Self.circle(at: dot.center, diameter: Self.taglineDot * (1 + 0.6 * heat))
            canvas.fill(Path(ellipseIn: rect), with: .color(LAMColor.accent.opacity(heat)))
            canvas.fill(Path(ellipseIn: rect), with: .color(rest.opacity(cooling)))
        }

        for tittle in tittles {
            let age = time - tittle.order * Self.taglineScan
            guard age > 0 else { continue }
            // Pops past full size, then settles, like the wordmark's dot.
            let settle = min(age / Self.taglineCool, 1)
            let swell = 1 + 0.6 * sin(.pi * settle) * (1 - settle * 0.5)
            canvas.fill(
                Path(ellipseIn: Self.circle(at: tittle.center, diameter: tittleSize * swell)),
                with: .color(LAMColor.accent)
            )
        }
    }

    /// One ring of enlarged signal-green field dots running out from the
    /// mark, holding its brightness most of the way.
    private func drawWave(in canvas: inout GraphicsContext, time: TimeInterval) {
        let progress = time / Self.waveDuration
        guard progress > 0, progress < 1 else { return }

        let radius = 60 + CGFloat(1 - pow(1 - progress, 3)) * reach
        let fade = 1 - progress * progress
        let band = Self.fieldPitch * 1.1

        for dot in field {
            let ring = max(0, 1 - abs(dot.distance - radius) / band) * fade
            guard ring > 0.05 else { continue }
            let linear = max(0, 1 - dot.distance / reach)
            canvas.fill(
                Path(ellipseIn: Self.circle(at: dot.point, diameter: Self.fieldDot * (1 + 1.4 * ring))),
                with: .color(LAMColor.accent.opacity(min(1, ring * (0.45 + 0.55 * linear))))
            )
        }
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

    /// Distance from a point to the nearest edge of a rectangle, zero inside.
    private static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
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

    private static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> Double {
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return Double(t * t * (3 - 2 * t))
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
