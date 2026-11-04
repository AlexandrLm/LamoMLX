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
                        .font(.body)
                        .lineSpacing(2)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(
                            Color.accentColor,
                            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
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
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
        .frame(maxWidth: 320, alignment: .trailing)
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - Assistant

    private var assistantMessage: some View {
        VStack(alignment: .leading, spacing: 9) {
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
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(message.reasoning.isEmpty ? "Думает…" : "Формулирует ответ…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 1)
            }

            if let errorMessage = message.errorMessage {
                errorNotice(errorMessage)
            }

            if message.endedWithoutAnswer || message.stopReason == .length {
                truncationNotice
            }

            if !message.text.isEmpty, let tokensPerSecond = message.tokensPerSecond {
                Text(speedCaption(tokensPerSecond))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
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

    private func errorNotice(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Ответ не завершён", systemImage: "exclamationmark.triangle")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)

            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let onRetry {
                Button("Повторить") {
                    onRetry()
                }
                .font(.footnote.weight(.medium))
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.secondary.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    private func speedCaption(_ tokensPerSecond: Double) -> String {
        let speed = tokensPerSecond.formatted(.number.precision(.fractionLength(1)))
        if let generated = message.generatedTokens, generated > 0 {
            return "\(speed) ток/с · \(generated) токенов"
        }
        return "\(speed) ток/с"
    }

    private var truncationNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                message.stopReason == .length
                    ? "Ответ оборван по лимиту токенов"
                    : "Модель не успела дописать ответ",
                systemImage: message.stopReason == .length ? "scissors" : "hourglass"
            )
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button("Повторить") {
                onRetry?()
            }
            .font(.footnote.weight(.medium))
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .disabled(onRetry == nil)
        }
        .padding(.vertical, 2)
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
