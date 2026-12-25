import SwiftUI

// Parts of a conversation. The chat and the notebook show the same bubbles,
// states and actions, so they are written once.

// MARK: - Question

/// A bubble with a slightly smaller radius at the author's bottom corner: the
/// message grows out of the right edge, as in familiar messengers.
struct UserBubble: View {
    let text: String
    var isBeingEdited = false

    private let shape = UnevenRoundedRectangle(
        topLeadingRadius: LAMRadius.bubble,
        bottomLeadingRadius: LAMRadius.bubble,
        bottomTrailingRadius: LAMRadius.chip,
        topTrailingRadius: LAMRadius.bubble,
        style: .continuous
    )

    var body: some View {
        Text(text)
            .font(LAMFont.body)
            .lineSpacing(3)
            .foregroundStyle(LAMColor.textPrimary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .lamSurface(
                shape,
                fill: LAMColor.surface,
                border: isBeingEdited ? LAMColor.accent : LAMColor.border,
                borderWidth: isBeingEdited ? LAMStroke.selected : LAMStroke.hairline)
    }
}

// MARK: - Answer states

/// No answer yet: a wave of dots and a label with a highlight.
struct AnswerStatusLine: View {
    let text: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            LAMActivityDots(active: true)

            Text(text)
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textSecondary)
                .shimmering(active: !reduceMotion)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// An error: the `danger` tone makes it visible in a long transcript.
struct AnswerErrorNotice: View {
    let detail: String
    let onRetry: (() -> Void)?

    var body: some View {
        LAMBannerShell(role: .danger) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: LAMBannerRole.danger.icon)
                    .font(LAMFont.icon(.medium))
                    .foregroundStyle(LAMColor.danger)
                    .frame(width: 16)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "Ответ не завершён"))
                        .font(LAMFont.label)
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(detail)
                        .font(LAMFont.note)
                        .foregroundStyle(LAMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let onRetry {
                        Button(String(localized: "Повторить")) {
                            onRetry()
                        }
                        .buttonStyle(LAMSecondaryButtonStyle(size: .compact))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Actions under an answer

/// The quiet row under a finished answer: icons, then a technical caption.
struct AnswerFooter<Actions: View>: View {
    var caption: String?
    @ViewBuilder let actions: Actions

    /// The first icon stands in the middle of its target (44 pt, 32 on a Mac).
    /// This puts it on the left edge of the answer.
    private static var iconInset: CGFloat {
        #if os(iOS)
            -15
        #else
            -9
        #endif
    }

    var body: some View {
        HStack(spacing: 0) {
            actions

            if let caption {
                Text(caption)
                    .font(LAMFont.caption)
                    .monospacedDigit()
                    .foregroundStyle(LAMColor.textTertiary)
                    .padding(.leading, 6)
            }

            Spacer(minLength: 0)
        }
        .padding(.leading, Self.iconInset)
        .padding(.top, -2)
    }
}

/// An icon action under the answer: quiet until it is pressed.
struct MessageActionButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        LAMIconButton(label: label) {
            action()
        } icon: {
            Image(systemName: systemImage)
                .font(LAMFont.icon(.regular, .regular))
                .foregroundStyle(LAMColor.textTertiary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
    }
}

/// Copying with confirmation: the icon turns into a check mark and back.
struct CopyAction: View {
    let text: String

    @State private var copied = false

    var body: some View {
        LAMIconButton(
            label: copied
                ? String(localized: "Скопировано") : String(localized: "Копировать")
        ) {
            Clipboard.copy(text)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                copied = false
            }
        } icon: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(LAMFont.icon(.regular, .regular))
                .foregroundStyle(
                    copied ? LAMColor.textPrimary : LAMColor.textTertiary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
    }
}

// MARK: - Composer

/// Send, or stop while an answer is being written.
struct ComposerActionButton: View {
    static let side: CGFloat = 44

    let isAnswering: Bool
    let isStopping: Bool
    let canSend: Bool
    let onSend: () -> Void
    let onStop: () -> Void

    var body: some View {
        Button(action: isAnswering ? onStop : onSend) {
            ZStack {
                if isStopping {
                    LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5, active: true)
                        .transition(.opacity)
                } else {
                    Image(systemName: isAnswering ? "stop.fill" : "arrow.up")
                        .font(LAMFont.icon(.large, .bold))
                        .foregroundStyle(LAMColor.onSignal)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: Self.side, height: Self.side)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Circle(), tint: LAMColor.signal, interactive: true)
        .disabled(isAnswering ? isStopping : !canSend)
        .lamAnimation(LAMMotion.move, value: isStopping)
        .accessibilityLabel(
            isAnswering ? String(localized: "Остановить") : String(localized: "Отправить"))
    }
}
