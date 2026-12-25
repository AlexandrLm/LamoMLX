import SwiftUI

/// The single capsule for facts, counts and states: an optional dot or icon,
/// uppercase technical text and one of three fills. Interactive pills use the
/// button styles instead; this one is read-only by design.
struct LAMBadge: View {
    enum Fill {
        case none
        case solid(Color)
        /// Ten-percent tint with a matching border, for status words.
        case tinted(Color)
    }

    enum Size {
        case compact
        case regular
    }

    enum Leading {
        case none
        case dot(Color)
        case icon(String)
    }

    let text: String
    var tint: Color = LAMColor.textSecondary
    var fill: Fill = .none
    var leading: Leading = .none
    var size: Size = .compact
    /// Off for names, numbers and file names.
    var uppercase = true

    /// The word for the object in use or the one to choose.
    static func active(_ text: String) -> LAMBadge {
        LAMBadge(text: text, tint: LAMColor.accent, fill: .tinted(LAMColor.accent))
    }

    static func count(_ text: String) -> LAMBadge {
        LAMBadge(text: text, fill: .solid(LAMColor.surfaceMuted), uppercase: false)
    }

    var body: some View {
        HStack(spacing: 4) {
            leadingSymbol

            Text(text)
                .font(LAMFont.micro)
                .tracking(uppercase ? LAMTracking.caption : 0)
                .textCase(uppercase ? .uppercase : nil)
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, size == .compact ? 6 : 8)
        .padding(.vertical, size == .compact ? 2 : 4)
        .background(backgroundFill, in: Capsule())
        .overlay(
            Capsule().strokeBorder(border, lineWidth: LAMStroke.hairline)
        )
        .fixedSize(horizontal: true, vertical: false)
    }

    private var backgroundFill: Color {
        switch fill {
        case .none: .clear
        case .solid(let color): color
        case .tinted(let color): LAMColor.wash(color)
        }
    }

    private var border: Color {
        if case .tinted(let color) = fill { return LAMColor.wash(color, 0.3) }
        return LAMColor.border
    }

    @ViewBuilder
    private var leadingSymbol: some View {
        switch leading {
        case .none:
            EmptyView()
        case .dot(let color):
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)
        case .icon(let name):
            Image(systemName: name)
                .font(LAMFont.icon(.tiny, .bold))
        }
    }
}

/// Outlined technical tag. Used for model facts and capability labels.
struct LAMTag: View {
    let text: String

    var body: some View {
        LAMBadge(text: text, size: .regular)
    }
}

/// Selectable technical chip for presets and options. Selected fills with the
/// signal color; idle sits on the muted surface with a hairline. `rounded`
/// switches between the capsule preset and the grid-cell rectangle.
struct LAMChoiceChip: View {
    let title: String
    let isSelected: Bool
    var fillsWidth = false
    var rounded = false

    var body: some View {
        // A circular corner larger than half the height is clamped to a
        // capsule, so one insettable shape covers both looks.
        let shape = rounded
            ? RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
            : RoundedRectangle(cornerRadius: 1_000, style: .circular)

        Text(title)
            .font(LAMFont.micro)
            .foregroundStyle(isSelected ? LAMColor.onSignal : LAMColor.textSecondary)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, rounded ? 4 : 10)
            .padding(.vertical, rounded ? 8 : 6)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background(isSelected ? LAMColor.signal : LAMColor.surfaceMuted, in: shape)
            .overlay {
                if !isSelected {
                    shape.strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline)
                }
            }
            .contentShape(shape)
    }
}

/// Flat icon plate used at the head of cards. No gradients, no shadows.
struct LAMIconTile: View {
    let systemName: String
    var side: CGFloat = 32
    var tint: Color = LAMColor.textPrimary

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)

        Image(systemName: systemName)
            .font(.system(size: side * 0.42, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: side, height: side)
            .lamSurface(shape, fill: LAMColor.surfaceMuted)
            .accessibilityHidden(true)
    }
}
/// Uppercase monospaced status with a presence dot.
struct LAMStatusCaption: View {
    let text: String
    var isActive = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isActive ? LAMColor.accent : LAMColor.textTertiary)
                .frame(width: 4, height: 4)

            Text(text)
                .lamCaption()
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
        }
    }
}
/// The single green presence light. It pops in first, then (optionally)
/// breathes. The pulse is a repeating animation, so SwiftUI does not
/// re-evaluate the body every frame.
struct LAMSignalDot: View {
    var color: Color = LAMColor.accent
    var diameter: CGFloat = 6
    var pulses = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var bright = false

    var body: some View {
        let phase = (pulses && !reduceMotion) ? (bright ? 1.0 : 0.0) : 1.0

        Circle()
            .fill(color)
            .frame(width: diameter, height: diameter)
            .opacity(shown ? 0.45 + 0.55 * phase : 0)
            .scaleEffect(shown ? 0.82 + 0.18 * phase : 0.01)
            .animation(
                reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.55),
                value: shown
            )
            .task(id: pulses && !reduceMotion) {
                shown = true
                if pulses, !reduceMotion {
                    bright = false
                    withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) {
                        bright = true
                    }
                } else {
                    withLAMAnimation(LAMMotion.fade) { bright = true }
                }
            }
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
    /// One colour for the dots on a filled button.
    var tint: Color?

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
                        .fill(active ? tint ?? LAMColor.accent : LAMColor.textTertiary)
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
// MARK: - Surface details

/// A faint dot grid for the empty transcript. It fades out toward the edges so
/// the content keeps the focus.
struct LAMDotField: View {
    var spacing: CGFloat = 22
    var dotDiameter: CGFloat = 1.4

    var body: some View {
        GeometryReader { proxy in
            LAMDotGrid(spacing: spacing, dotDiameter: dotDiameter)
                .fill(LAMColor.border)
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

/// A regular grid of round dots as one path: the brand's texture for
/// backdrops and active surfaces. A single fill covers thousands of dots, so
/// it stays one draw call however large the view is. `nonisolated`: SwiftUI
/// evaluates shape paths off the main actor.
nonisolated struct LAMDotGrid: Shape {
    var spacing: CGFloat = 22
    var dotDiameter: CGFloat = 1.4

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard spacing > 0, dotDiameter > 0 else { return path }

        var rowY = rect.minY + spacing / 2
        while rowY < rect.maxY {
            var columnX = rect.minX + spacing / 2
            while columnX < rect.maxX {
                path.addEllipse(in: CGRect(
                    x: columnX - dotDiameter / 2,
                    y: rowY - dotDiameter / 2,
                    width: dotDiameter,
                    height: dotDiameter
                ))
                columnX += spacing
            }
            rowY += spacing
        }
        return path
    }
}
