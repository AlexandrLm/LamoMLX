import SwiftUI

// MARK: - Wordmark

/// The lowercase dot-matrix `lam` signature from the master artwork: the
/// signal dot is the top of the `l`, not a badge beside the word. Use it for
/// identity, not as a heading for every screen.
struct LAMWordmark: View {
    var dotSize: CGFloat = 3.5
    var spacing: CGFloat = 3
    var color: Color = LAMColor.textPrimary
    var isLive = false
    var animates = false

    var body: some View {
        let layout = DotMatrixLayout.wordmark(dotSize: dotSize, spacing: spacing)
        // The artwork draws the signal dot larger than the letter dots.
        let signalDiameter = dotSize * 1.5
        let inset = (dotSize - signalDiameter) / 2

        DotMatrixText(
            text: "lam",
            layout: layout,
            dotSize: dotSize,
            spacing: spacing,
            color: color,
            animates: animates
        )
        .overlay(alignment: .topLeading) {
            LAMSignalDot(diameter: signalDiameter, pulses: isLive)
                .offset(x: inset, y: inset)
        }
        .frame(
            width: layout.size.width,
            height: layout.size.height,
            alignment: .topLeading
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("LAM")
    }
}

// MARK: - Wordmark geometry

extension DotMatrixLayout {
    /// The `lam` mark from the brand artwork, on one shared grid. Column
    /// offsets are the artwork's own: the letters are not evenly spaced.
    static func wordmark(dotSize: CGFloat, spacing: CGFloat) -> DotMatrixLayout {
        let cell = dotSize + spacing
        var dots: [Dot] = []

        func add(_ column: Double, _ row: Int) {
            dots.append(
                Dot(
                    xPosition: CGFloat(column) * cell,
                    yPosition: CGFloat(row) * cell,
                    delay: 0
                )
            )
        }

        // l: five stem dots under the green cap and a rounded foot.
        for row in 1...5 {
            add(0, row)
        }
        add(1, 6)

        // a and m are x-height letters: they start on row 2.
        let a: [(row: Int, columns: [Double])] = [
            (2, [1, 2, 3]),
            (3, [0, 4]),
            (4, [0, 4]),
            (5, [0, 4]),
            (6, [1, 2, 3, 4]),
        ]
        for entry in a {
            for column in entry.columns {
                add(2.58 + column, entry.row)
            }
        }

        let m: [(row: Int, columns: [Double])] = [
            (2, [1, 2, 4, 5]),
            (3, [0, 3, 6]),
            (4, [0, 3, 6]),
            (5, [0, 3, 6]),
            (6, [0, 3, 6]),
        ]
        for entry in m {
            for column in entry.columns {
                add(8.43 + column, entry.row)
            }
        }

        let maxX = dots.map(\.xPosition).max() ?? 0
        let maxY = dots.map(\.yPosition).max() ?? 0
        let span = max(maxX, 1)

        // Left-to-right assembly, as in `DotMatrixFont.layout`.
        for index in dots.indices {
            dots[index].delay = 0.6 * Double(dots[index].xPosition / span)
        }

        return DotMatrixLayout(
            dots: dots,
            size: CGSize(width: maxX + dotSize, height: maxY + dotSize)
        )
    }
}

/// The single green presence light. It pops in first, then (optionally)
/// breathes. The pulse is a repeating animation, so SwiftUI does not
/// re-evaluate the body every frame.
struct LAMSignalDot: View {
    var diameter: CGFloat = 6
    var pulses = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var bright = false

    var body: some View {
        let phase = (pulses && !reduceMotion) ? (bright ? 1.0 : 0.0) : 1.0

        Circle()
            .fill(LAMColor.accent)
            .frame(width: diameter, height: diameter)
            .opacity(shown ? 0.45 + 0.55 * phase : 0)
            .scaleEffect(shown ? 0.82 + 0.18 * phase : 0.01)
            .animation(
                reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.55),
                value: shown
            )
            .task(id: pulses) {
                shown = true
                if pulses, !reduceMotion {
                    bright = false
                    withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) {
                        bright = true
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.25)) { bright = true }
                }
            }
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}

// MARK: - Activity

/// A five-dot wave used while the model is thinking or loading. It replaces
/// the system spinner so activity is expressed in the brand's own vocabulary.
struct LAMActivityDots: View {
    var dotCount = 5
    var diameter: CGFloat = 3.5
    var spacing: CGFloat = 3
    var active = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(
            .animation(minimumInterval: 1 / 30, paused: !active || reduceMotion)
        ) { context in
            let time = context.date.timeIntervalSinceReferenceDate

            HStack(spacing: spacing) {
                ForEach(0..<dotCount, id: \.self) { index in
                    let wave = active && !reduceMotion
                        ? max(0, sin(time * 3.4 - Double(index) * 0.6))
                        : 0
                    Circle()
                        .fill(active ? LAMColor.accent : LAMColor.textTertiary)
                        .frame(width: diameter, height: diameter)
                        .opacity(0.28 + 0.72 * wave)
                        .scaleEffect(0.82 + 0.28 * wave)
                }
            }
        }
        .frame(height: diameter + 1)
        .accessibilityElement()
        .accessibilityLabel(active ? String(localized: "Модель работает") : String(localized: "Ожидание"))
    }
}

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

// MARK: - Surface details

/// A faint dot grid for the empty transcript. It fades out toward the edges so
/// the content keeps the focus.
struct LAMDotField: View {
    var spacing: CGFloat = 22
    var dotDiameter: CGFloat = 1.4

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                var rowY: CGFloat = spacing / 2
                while rowY < size.height {
                    var columnX: CGFloat = spacing / 2
                    while columnX < size.width {
                        let rect = CGRect(
                            x: columnX - dotDiameter / 2,
                            y: rowY - dotDiameter / 2,
                            width: dotDiameter,
                            height: dotDiameter
                        )
                        context.fill(Path(ellipseIn: rect), with: .color(LAMColor.border))
                        columnX += spacing
                    }
                    rowY += spacing
                }
            }
            .mask(
                RadialGradient(
                    colors: [.black, .black.opacity(0.55), .clear],
                    center: .center,
                    startRadius: 20,
                    endRadius: max(proxy.size.width, proxy.size.height) * 0.48
                )
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Flat icon plate used at the head of cards. No gradients, no shadows.
struct LAMIconTile: View {
    let systemName: String
    var side: CGFloat = 38

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: side * 0.42, weight: .medium))
            .foregroundStyle(LAMColor.textPrimary)
            .frame(width: side, height: side)
            .background(
                RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
                    .fill(LAMColor.surfaceMuted)
            )
            .overlay(
                RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
                    .strokeBorder(LAMColor.border, lineWidth: 0.75)
            )
    }
}

/// Uppercase monospaced status with a presence dot.
struct LAMStatusCaption: View {
    let text: String
    var isActive = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isActive ? LAMColor.accent : LAMColor.textTertiary)
                .frame(width: 4, height: 4)

            Text(text)
                .font(LAMFont.micro())
                .tracking(1.1)
                .textCase(.uppercase)
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
        }
    }
}

/// Outlined technical tag. Used for model facts and capability labels.
struct LAMTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(LAMFont.micro(10))
            .tracking(0.7)
            .textCase(.uppercase)
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay(
                Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75)
            )
    }
}

// MARK: - Button styles

struct LAMPrimaryButtonStyle: ButtonStyle {
    var compact = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(LAMFont.label(compact ? 12 : 13))
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 7 : 10)
            .background(
                Capsule()
                    .fill(
                        LAMColor.signal.opacity(
                            isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.35
                        )
                    )
            )
            .foregroundStyle(
                isEnabled ? LAMColor.onSignal : LAMColor.textTertiary
            )
            .contentShape(Capsule())
    }
}

struct LAMSecondaryButtonStyle: ButtonStyle {
    var compact = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(LAMFont.label(compact ? 12 : 13))
            .foregroundStyle(LAMColor.textPrimary)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 7 : 10)
            .background(
                Capsule()
                    .fill(
                        LAMColor.surfaceMuted.opacity(
                            configuration.isPressed ? 0.55 : 1
                        )
                    )
            )
            .overlay(
                Capsule()
                    .strokeBorder(LAMColor.border, lineWidth: 0.75)
            )
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

extension View {
    /// A moving highlight for labels that are actively working.
    @ViewBuilder
    func shimmering(active: Bool) -> some View {
        if active {
            modifier(ShimmerModifier())
        } else {
            self
        }
    }
}

private struct ShimmerModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.mask {
                // 30 fps is enough for a slow highlight; 60–120 Hz only burns
                // energy without a visible difference.
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    let time = context.date.timeIntervalSinceReferenceDate
                    let phase = (time.truncatingRemainder(dividingBy: 1.6) / 1.6) * 2.0 - 0.5

                    LinearGradient(
                        colors: [.black.opacity(0.4), .black, .black.opacity(0.4)],
                        startPoint: UnitPoint(x: phase - 0.35, y: 0.5),
                        endPoint: UnitPoint(x: phase + 0.35, y: 0.5)
                    )
                }
            }
        }
    }
}