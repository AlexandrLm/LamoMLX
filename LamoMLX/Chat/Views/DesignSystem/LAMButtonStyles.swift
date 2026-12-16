import SwiftUI

// MARK: - Button styles

struct LAMPrimaryButtonStyle: ButtonStyle {
    var compact = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lamButtonLayout(compact: compact)
            .background(
                LAMColor.signal.opacity(
                    isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.35
                ),
                in: Capsule()
            )
            .foregroundStyle(
                isEnabled ? LAMColor.onSignal : LAMColor.textTertiary
            )
            .contentShape(Capsule())
    }
}

/// Press feedback for custom tappable surfaces: an optional tinted backdrop,
/// a small scale and opacity change, all gated by Reduce Motion. Replaces the
/// per-view `ButtonStyle` copies that used to repeat this by hand.
struct LAMPressableStyle: ButtonStyle {
    enum Shape {
        case none
        case rounded(CGFloat)
        case capsule
        case circle
    }

    var shape: Shape = .none
    var highlight: Color?
    var scale: CGFloat = 1
    var pressedOpacity: Double = 1
    var animation: Animation = .easeOut(duration: 0.12)

    func makeBody(configuration: Configuration) -> some View {
        PressableBody(
            configuration: configuration,
            shape: shape,
            highlight: highlight,
            scale: scale,
            pressedOpacity: pressedOpacity,
            animation: animation
        )
    }

    private struct PressableBody: View {
        let configuration: Configuration
        let shape: Shape
        let highlight: Color?
        let scale: CGFloat
        let pressedOpacity: Double
        let animation: Animation

        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .background { backdrop }
                .scaleEffect(isEnabled && configuration.isPressed ? scale : 1)
                .opacity(isEnabled && configuration.isPressed ? pressedOpacity : 1)
                .lamAnimation(animation, value: configuration.isPressed)
                .lamAnimation(.easeOut(duration: 0.14), value: isHovered)
                .onHover { hovering in
                    // Without a highlight hover has nothing to draw; skip the
                    // state write so the row does not re-render on every pass.
                    if highlight != nil { isHovered = hovering }
                }
        }

        @ViewBuilder
        private var backdrop: some View {
            if let highlight, isEnabled {
                let fill = highlight.opacity(
                    configuration.isPressed ? 1 : (isHovered ? 0.55 : 0)
                )
                switch shape {
                case .none:
                    fill
                case .rounded(let radius):
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
                case .capsule:
                    Capsule().fill(fill)
                case .circle:
                    Circle().fill(fill)
                }
            }
        }
    }
}

/// Full-width destructive action on a quiet danger panel. Used for
/// irreversible memory actions so they read as buttons, not links.
struct LAMDangerButtonStyle: ButtonStyle {
    var compact = false

    @Environment(\.isEnabled) private var isEnabled

    private let shape = RoundedRectangle(
        cornerRadius: LAMRadius.control,
        style: .continuous
    )

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(LAMColor.danger)
            .lamButtonLayout(compact: compact, horizontal: 14)
            .frame(maxWidth: .infinity)
            .background(
                LAMColor.danger.opacity(configuration.isPressed ? 0.16 : 0.08),
                in: shape
            )
            .overlay(shape.strokeBorder(LAMColor.danger.opacity(0.25), lineWidth: 0.75))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(shape)
    }
}

struct LAMSecondaryButtonStyle: ButtonStyle {
    var compact = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(LAMColor.textPrimary)
            .lamButtonLayout(compact: compact)
            .background(
                LAMColor.surfaceMuted.opacity(configuration.isPressed ? 0.55 : 1),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(LAMColor.border, lineWidth: 0.75)
            )
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

private extension View {
    /// Shared type and padding for the label-sized buttons.
    func lamButtonLayout(compact: Bool, horizontal: CGFloat = 16) -> some View {
        font(LAMFont.label(compact ? 12 : 13))
            .padding(.horizontal, compact ? 12 : horizontal)
            .padding(.vertical, compact ? 7 : 10)
    }
}
