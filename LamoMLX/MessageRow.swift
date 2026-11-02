import Foundation
import SwiftUI

struct MessageRow: View {
    let message: ChatMessage
    let assistantName: String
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
            Spacer(minLength: 56)

            Text(message.text)
                .font(.body)
                .lineSpacing(3)
                .foregroundStyle(.white)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .background(
                    LinearGradient(
                        colors: [Color.accentColor, Color.accentColor.opacity(0.82)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: - Assistant

    private var assistantMessage: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.indigo, Color.purple],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "sparkles")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 20, height: 20)

                Text(assistantName)
                    .font(.caption.weight(.semibold))
                    .tracking(0.4)
                    .foregroundStyle(.secondary)
            }

            if !message.reasoning.isEmpty {
                ReasoningBlock(
                    text: message.reasoning,
                    isStreaming: message.isStreaming,
                    isWaitingForAnswer: message.text.isEmpty
                )
            }

            if !message.text.isEmpty {
                FormattedText(text: message.text, isStreaming: message.isStreaming)
            } else if message.isStreaming {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(message.reasoning.isEmpty ? "Думает…" : "Формулирует ответ…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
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
    }

    private var truncationNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Модель не успела дописать ответ", systemImage: "hourglass")
                .font(.callout)
                .foregroundStyle(.secondary)

            Button {
                onRetry?()
            } label: {
                Label("Повторить", systemImage: "arrow.clockwise")
                    .font(.callout.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(onRetry == nil)
        }
        .padding(.vertical, 2)
    }
}

/// Collapsible "thoughts" card. It starts collapsed and only shows a short
/// live preview, so long reasoning never pushes the answer off screen.
struct ReasoningBlock: View {
    let text: String
    let isStreaming: Bool
    let isWaitingForAnswer: Bool

    @State private var isExpanded = false

    var body: some View {
        let previewText = preview

        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.26)) {
                    isExpanded.toggle()
                }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "brain.head.profile")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.indigo)

                        Text("Размышления")
                            .font(.subheadline.weight(.semibold))

                        if isStreaming, isWaitingForAnswer {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("думает")
                                    .font(.caption2)
                            }
                            .foregroundStyle(.secondary)
                        } else {
                            Text(wordCountLabel)
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 8)

                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? -180 : 0))
                    }

                    if !isExpanded, !previewText.isEmpty {
                        Text(previewText)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .accessibilityLabel(isExpanded ? "Скрыть размышления" : "Показать размышления")
            .accessibilityValue(isExpanded ? "развёрнуто" : "свёрнуто")

            if isExpanded {
                Divider()
                    .opacity(0.5)
                    .padding(.horizontal, 12)

                FormattedText(text: text, compact: true, isStreaming: isStreaming)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            LinearGradient(
                colors: [Color.indigo.opacity(0.10), Color.purple.opacity(0.04)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.indigo.opacity(0.16))
        )
    }

    private var preview: String {
        guard !isExpanded else { return "" }

        // Only the newest thought fits in one line; flattening the whole
        // reasoning text on every token is wasted work.
        let flattened = text.suffix(400)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !flattened.isEmpty else { return "" }

        let limit = 160
        guard flattened.count > limit else { return flattened }

        // While the model is still thinking, show the freshest thought.
        if isStreaming {
            return "…" + String(flattened.suffix(limit))
        }
        return String(flattened.prefix(limit)) + "…"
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
