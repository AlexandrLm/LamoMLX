import SwiftUI

// MARK: - Wordmark

/// The dot-matrix LAM signature with its signal dot. Use it for identity,
/// not as a heading for every screen.
struct LAMWordmark: View {
    var dotSize: CGFloat = 3.5
    var spacing: CGFloat = 3
    var color: Color = LAMColor.textPrimary
    var isLive = false
    var animates = false

    var body: some View {
        let signalDiameter = max(3, dotSize * 1.1)

        DotMatrixText(
            text: "LAM",
            dotSize: dotSize,
            spacing: spacing,
            color: color,
            animates: animates
        )
        .overlay(alignment: .topTrailing) {
            LAMSignalDot(diameter: signalDiameter, pulses: isLive)
                .offset(
                    x: signalDiameter + spacing,
                    y: -signalDiameter * 0.55
                )
        }
        .padding(.trailing, signalDiameter + spacing)
        .padding(.top, signalDiameter * 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("LAM")
    }
}

/// The single green presence light.
struct LAMSignalDot: View {
    var diameter: CGFloat = 6
    var pulses = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(
            .animation(minimumInterval: 1 / 30, paused: !pulses || reduceMotion)
        ) { context in
            let phase = pulses && !reduceMotion
                ? (sin(context.date.timeIntervalSinceReferenceDate * 3.2) + 1) / 2
                : 1

            Circle()
                .fill(LAMColor.signal)
                .frame(width: diameter, height: diameter)
                .opacity(0.45 + 0.55 * phase)
                .scaleEffect(0.82 + 0.18 * phase)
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
                        .fill(active ? LAMColor.signal : LAMColor.textTertiary)
                        .frame(width: diameter, height: diameter)
                        .opacity(0.28 + 0.72 * wave)
                        .scaleEffect(0.82 + 0.28 * wave)
                }
            }
        }
        .frame(height: diameter + 1)
        .accessibilityElement()
        .accessibilityLabel(active ? "Модель работает" : "Ожидание")
    }
}

/// Thin progress track with a dot at the leading edge of the fill.
struct LAMProgressBar: View {
    let value: Double
    var tint: Color = LAMColor.signal

    var body: some View {
        GeometryReader { proxy in
            let fraction = min(1, max(0, value))
            let width = proxy.size.width * fraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LAMColor.border)
                    .frame(height: 2)

                Capsule()
                    .fill(tint)
                    .frame(width: max(0, width), height: 2)

                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                    .offset(x: max(0, min(proxy.size.width - 6, width - 3)))
                    .opacity(fraction > 0 ? 1 : 0)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityValue(Text("\(Int((value * 100).rounded()))%"))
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
                .fill(isActive ? LAMColor.signal : LAMColor.textTertiary)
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
            mask {
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let p = (t.truncatingRemainder(dividingBy: 1.6) / 1.6) * 2.0 - 0.5

                    LinearGradient(
                        colors: [.black.opacity(0.4), .black, .black.opacity(0.4)],
                        startPoint: UnitPoint(x: p - 0.35, y: 0.5),
                        endPoint: UnitPoint(x: p + 0.35, y: 0.5)
                    )
                }
            }
        } else {
            self
        }
    }
}
