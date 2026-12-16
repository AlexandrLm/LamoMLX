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
    var borderTint: Color = LAMColor.border
    var leading: Leading = .none
    var size: Size = .regular
    var uppercase = true
    var tracking: CGFloat = 0.7

    var body: some View {
        HStack(spacing: leadingSpacing) {
            leadingSymbol

            Text(text)
                .font(LAMFont.micro(10))
                .tracking(tracking)
                .textCase(uppercase ? .uppercase : nil)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, size == .compact ? 6 : 8)
        .padding(.vertical, size == .compact ? 2 : 4)
        .background(backgroundFill)
        .clipShape(Capsule())
        .overlay(
            Capsule().strokeBorder(borderTint, lineWidth: 0.75)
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

    private var leadingSpacing: CGFloat {
        switch leading {
        case .none: 0
        case .dot: 5
        case .icon: 3
        }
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
                .font(.system(size: 8, weight: .bold))
        }
    }
}

/// Outlined technical tag. Used for model facts and capability labels.
struct LAMTag: View {
    let text: String

    var body: some View {
        LAMBadge(text: text)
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
        Text(title)
            .font(.system(.caption2, design: .monospaced, weight: .medium))
            .foregroundStyle(isSelected ? LAMColor.onSignal : LAMColor.textSecondary)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, rounded ? 4 : 9)
            .padding(.vertical, rounded ? 7 : 5)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background(backgroundFill)
            .overlay(borderStroke)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private var backgroundFill: some View {
        if rounded {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? LAMColor.signal : LAMColor.surfaceMuted)
        } else {
            Capsule()
                .fill(isSelected ? LAMColor.signal : LAMColor.surfaceMuted)
        }
    }

    @ViewBuilder
    private var borderStroke: some View {
        if rounded {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.clear : LAMColor.border,
                    lineWidth: 0.75
                )
        } else {
            Capsule()
                .strokeBorder(
                    isSelected ? Color.clear : LAMColor.border,
                    lineWidth: 0.75
                )
        }
    }
}
import SwiftUI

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
import SwiftUI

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
import SwiftUI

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
import SwiftUI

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
import SwiftUI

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
