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
        .frame(maxWidth: .infinity, alignment: .trailing)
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

            if message.endedWithoutAnswer {
                truncationNotice
            }

            if !message.text.isEmpty, let tokensPerSecond = message.tokensPerSecond {
                Text("\(tokensPerSecond.formatted(.number.precision(.fractionLength(1)))) ток/с")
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

    private var truncationNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Модель не успела дописать ответ", systemImage: "hourglass")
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

/// A compact trace of a tool the model decided to use.
private struct ToolActivityRow: View {
    let activity: ToolActivity

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: activity.symbolName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(activity.title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)

                if !activity.detail.isEmpty {
                    Text(activity.detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 6)

            status
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            Color.secondary.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        switch activity.state {
        case .running:
            ProgressView()
                .controlSize(.mini)
        case .finished:
            Image(systemName: "checkmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
        }
    }
}

/// A quiet disclosure row for the model's private reasoning. It starts
/// collapsed so long thoughts never push the answer off screen.
struct ReasoningBlock: View {
    let text: String
    let isStreaming: Bool
    let isWaitingForAnswer: Bool
    let isExpanded: Bool
    var onToggle: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.25)) {
                    onToggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                        .font(.caption)

                    Text("Размышления")
                        .font(.footnote.weight(.medium))

                    Text(wordCountLabel)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)

                    if isStreaming, isWaitingForAnswer {
                        ProgressView()
                            .controlSize(.mini)
                            .padding(.leading, 2)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Скрыть размышления" : "Показать размышления")
            .accessibilityValue(isExpanded ? "развёрнуто" : "свёрнуто")

            if isExpanded {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(.quaternary)
                        .frame(width: 2)

                    FormattedText(text: text, compact: true, isStreaming: isStreaming)
                        .foregroundStyle(.secondary)
                }
                .transition(.opacity)
            }
        }
    }

    private var wordCount: Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    private var wordCountLabel: String {
        "\(wordCount) \(Self.wordForm(wordCount))"
    }

    private static func wordForm(_ count: Int) -> String {
        let lastTwo = count % 100
        if (11...14).contains(lastTwo) {
            return "слов"
        }
        switch count % 10 {
        case 1: return "слово"
        case 2...4: return "слова"
        default: return "слов"
        }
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
