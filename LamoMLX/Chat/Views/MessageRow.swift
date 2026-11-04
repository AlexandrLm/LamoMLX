import SwiftUI

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

struct MessageRow: View {
    let message: ChatMessage
    let isReasoningExpanded: Bool
    var onToggleReasoning: () -> Void = {}
    var onRetry: (() -> Void)? = nil

    var body: some View {
        if message.role == .user {
            userMessage
        } else {
            assistantMessage
        }
    }

    // MARK: - User

    private var userMessage: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Spacer(minLength: 52)

            VStack(alignment: .trailing, spacing: 6) {
                if !message.images.isEmpty {
                    imageStrip
                }

                if !message.text.isEmpty {
                    Text(message.text)
                        .font(LAMFont.body(16))
                        .lineSpacing(3)
                        .foregroundStyle(LAMColor.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(
                                cornerRadius: 18,
                                style: .continuous
                            )
                            .fill(LAMColor.surface)
                        )
                        .overlay(
                            RoundedRectangle(
                                cornerRadius: 18,
                                style: .continuous
                            )
                            .strokeBorder(LAMColor.border, lineWidth: 0.75)
                        )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var imageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(message.images) { image in
                    ChatImageView(image: image)
                        .frame(width: 156, height: 156)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(LAMColor.border, lineWidth: 0.75)
                        )
                }
            }
        }
        .frame(maxWidth: 320, alignment: .trailing)
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - Assistant

    private var assistantMessage: some View {
        VStack(alignment: .leading, spacing: 9) {
            authorLine

            if !message.reasoning.isEmpty {
                ReasoningBlock(
                    text: message.reasoning,
                    isStreaming: message.isStreaming,
                    isWaitingForAnswer: message.text.isEmpty,
                    isExpanded: isReasoningExpanded,
                    onToggle: onToggleReasoning
                )
            }

            if !message.toolActivities.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(message.toolActivities) { activity in
                        ToolActivityRow(activity: activity)
                    }
                }
            }

            if !message.text.isEmpty {
                FormattedText(text: message.text, isStreaming: message.isStreaming)
            } else if message.isStreaming {
                HStack(spacing: 9) {
                    LAMActivityDots(active: true)

                    Text(
                        message.reasoning.isEmpty
                            ? "Думает…" : "Формулирует ответ…"
                    )
                    .font(LAMFont.mono(11))
                    .foregroundStyle(LAMColor.textSecondary)
                }
                .padding(.vertical, 3)
            }

            if let errorMessage = message.errorMessage {
                errorNotice(errorMessage)
            }

            if message.endedWithoutAnswer || message.stopReason == .length {
                truncationNotice
            }

            if !message.text.isEmpty, let tokensPerSecond = message.tokensPerSecond {
                Text(speedCaption(tokensPerSecond))
                    .font(LAMFont.micro(9.5))
                    .tracking(0.5)
                    .foregroundStyle(LAMColor.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if !message.text.isEmpty {
                Button("Копировать", systemImage: "doc.on.doc") {
                    Clipboard.copy(message.text)
                }
            }

            if let onRetry, !message.isStreaming {
                Button("Повторить ответ", systemImage: "arrow.clockwise") {
                    onRetry()
                }
            }
        }
    }

    private var authorLine: some View {
        HStack(spacing: 6) {
            LAMSignalDot(diameter: 4, pulses: message.isStreaming)

            Text("LAM")
                .font(LAMFont.micro(9.5))
                .tracking(1.6)
                .foregroundStyle(LAMColor.textSecondary)

            if message.isStreaming, !message.text.isEmpty {
                LAMActivityDots(dotCount: 3, diameter: 2.5, spacing: 2.5)
                    .padding(.leading, 2)
            }

            Spacer(minLength: 0)
        }
    }

    private func errorNotice(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Ответ не завершён", systemImage: "exclamationmark")
                .font(LAMFont.label(12))
                .foregroundStyle(LAMColor.textPrimary)

            Text(message)
                .font(LAMFont.body(13))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let onRetry {
                Button("Повторить") {
                    onRetry()
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
        )
    }

    private func speedCaption(_ tokensPerSecond: Double) -> String {
        let speed = tokensPerSecond.formatted(.number.precision(.fractionLength(1)))
        if let generated = message.generatedTokens, generated > 0 {
            return "\(speed) ТОК/С · \(generated) ТОКЕНОВ"
        }
        return "\(speed) ТОК/С"
    }

    private var truncationNotice: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(
                message.stopReason == .length
                    ? "Ответ оборван по лимиту токенов"
                    : "Модель не успела дописать ответ",
                systemImage: message.stopReason == .length ? "scissors" : "hourglass"
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)

            if onRetry != nil {
                Button("Повторить") {
                    onRetry?()
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            }
        }
        .padding(.vertical, 2)
    }
}

extension MessageRow: Equatable {
    /// Callbacks are intentionally ignored: they capture the same model and
    /// message id, and comparing them would defeat SwiftUI's row reuse.
    static func == (lhs: MessageRow, rhs: MessageRow) -> Bool {
        lhs.message == rhs.message && lhs.isReasoningExpanded == rhs.isReasoningExpanded
    }
}

private enum Clipboard {
    static func copy(_ text: String) {
        #if os(iOS)
            UIPasteboard.general.string = text
        #elseif os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
