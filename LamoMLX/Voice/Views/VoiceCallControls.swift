import SwiftUI

/// Mute, end, interrupt. The end button is always in the middle, and nothing
/// moves when a neighbour cannot be used.
struct VoiceCallControls: View {
    let isMuted: Bool
    let canMute: Bool
    let canInterrupt: Bool
    let onMute: () -> Void
    let onEnd: () -> Void
    let onInterrupt: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VoiceCallButton(
                title: isMuted
                    ? String(localized: "Включить микрофон") : String(localized: "Выключить микрофон"),
                caption: String(localized: "Микрофон"),
                symbol: isMuted ? "mic.slash.fill" : "mic.fill",
                style: isMuted ? .inverted : .quiet, action: onMute
            )
            .disabled(!canMute)
            .keyboardShortcut("m", modifiers: [])

            VoiceCallButton(
                title: String(localized: "Завершить звонок"),
                caption: String(localized: "Завершить"),
                symbol: "phone.down.fill", style: .end, action: onEnd
            )
            .keyboardShortcut(.cancelAction)

            VoiceCallButton(
                title: String(localized: "Перебить"),
                caption: String(localized: "Перебить"),
                symbol: "hand.raised.fill", style: .quiet, action: onInterrupt
            )
            .disabled(!canInterrupt)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityHint(String(localized: "Остановить ответ и начать говорить"))
        }
        .frame(maxWidth: 400)
        .frame(maxWidth: .infinity)
    }
}

private struct VoiceCallButton: View {
    enum Style {
        case quiet, inverted, end
    }

    let title: String
    let caption: String
    let symbol: String
    let style: Style
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(LAMFont.icon(.hero, .semibold))
                    .foregroundStyle(foreground)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 64, height: 64)
                    .background(fill, in: Circle())
                    .overlay {
                        if style == .quiet {
                            Circle().strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline)
                        }
                    }

                // Three large captions do not fit side by side; the long
                // press shows them instead.
                if !typeSize.isAccessibilitySize {
                    Text(caption)
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.lamIcon)
        .opacity(isEnabled ? 1 : LAMOpacity.disabled)
        .lamAnimation(LAMMotion.fade, value: isEnabled)
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
        .help(title)
    }

    private var foreground: Color {
        switch style {
        case .quiet: LAMColor.textPrimary
        case .inverted: LAMColor.background
        case .end: .white
        }
    }

    private var fill: Color {
        switch style {
        case .quiet: LAMColor.surfaceMuted
        case .inverted: LAMColor.textPrimary
        case .end: LAMColor.dangerFill
        }
    }
}
