import SwiftUI

// MARK: - Button styles

enum LAMButtonSize {
    /// Inside a notice or next to text.
    case compact
    case regular
    /// The way forward on a full-screen page: as wide as the page.
    case large
}

struct LAMPrimaryButtonStyle: ButtonStyle {
    var size = LAMButtonSize.regular

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lamButtonLayout(size)
            .background(
                LAMColor.signal.opacity(
                    isEnabled ? (configuration.isPressed ? 0.72 : 1) : LAMOpacity.disabled
                ),
                in: Capsule()
            )
            .foregroundStyle(
                isEnabled ? LAMColor.onSignal : LAMColor.textTertiary
            )
            .contentShape(Capsule())
    }
}

// The four kinds of press feedback. A new button picks one of these instead of
// its own numbers.
extension ButtonStyle where Self == LAMPressableStyle {
    /// A whole card or panel: it gives a little under the finger.
    static var lamCard: Self { .init(scale: 0.985, pressedOpacity: 0.88) }

    /// Icons, chips and small tiles.
    static var lamIcon: Self { .init(scale: 0.94, pressedOpacity: 0.7) }

    /// Text and values without a shape of their own.
    static var lamText: Self { .init(pressedOpacity: 0.6) }

    /// A row of a list: its background lights up, also under the pointer.
    static var lamRow: Self { lamRow(in: .none) }

    static func lamRow(in shape: LAMPressableStyle.Shape) -> Self {
        .init(shape: shape, highlight: LAMColor.textPrimary.opacity(0.06))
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

    func makeBody(configuration: Configuration) -> some View {
        PressableBody(
            configuration: configuration,
            shape: shape,
            highlight: highlight,
            scale: scale,
            pressedOpacity: pressedOpacity
        )
    }

    private struct PressableBody: View {
        let configuration: Configuration
        let shape: Shape
        let highlight: Color?
        let scale: CGFloat
        let pressedOpacity: Double

        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .background { backdrop }
                .scaleEffect(isEnabled && configuration.isPressed ? scale : 1)
                .opacity(isEnabled && configuration.isPressed ? pressedOpacity : 1)
                .lamAnimation(LAMMotion.press, value: configuration.isPressed)
                .lamAnimation(LAMMotion.press, value: isHovered)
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

struct LAMSecondaryButtonStyle: ButtonStyle {
    var size = LAMButtonSize.regular

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(LAMColor.textPrimary)
            .lamButtonLayout(size)
            .background(
                LAMColor.surfaceMuted.opacity(configuration.isPressed ? 0.55 : 1),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline)
            )
            .opacity(isEnabled ? 1 : LAMOpacity.disabled)
            .contentShape(Capsule())
    }
}

private extension View {
    /// Shared type and padding of the text buttons.
    @ViewBuilder
    func lamButtonLayout(_ size: LAMButtonSize) -> some View {
        switch size {
        case .compact:
            font(LAMFont.label).padding(.horizontal, 12).padding(.vertical, 6)
        case .regular:
            font(LAMFont.label).padding(.horizontal, 16).padding(.vertical, 10)
        case .large:
            font(LAMFont.heading)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
        }
    }
}
