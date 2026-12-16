import SwiftUI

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
        configuration.label
            .background { backdrop(pressed: configuration.isPressed) }
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .lamAnimation(animation, value: configuration.isPressed)
    }

    @ViewBuilder
    private func backdrop(pressed: Bool) -> some View {
        if let highlight {
            switch shape {
            case .none:
                highlight.opacity(pressed ? 1 : 0)
            case .rounded(let radius):
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(highlight.opacity(pressed ? 1 : 0))
            case .capsule:
                Capsule().fill(highlight.opacity(pressed ? 1 : 0))
            case .circle:
                Circle().fill(highlight.opacity(pressed ? 1 : 0))
            }
        }
    }
}

/// Full-width destructive action on a quiet danger panel. Used for
/// irreversible memory actions so they read as buttons, not links.
struct LAMDangerButtonStyle: ButtonStyle {
    var compact = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(LAMFont.label(compact ? 12 : 13))
            .foregroundStyle(LAMColor.danger)
            .padding(.horizontal, compact ? 12 : 14)
            .padding(.vertical, compact ? 7 : 10)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                    .fill(
                        LAMColor.danger.opacity(
                            configuration.isPressed ? 0.16 : 0.08
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                    .strokeBorder(LAMColor.danger.opacity(0.25), lineWidth: 0.75)
            )
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(
                RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
            )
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
