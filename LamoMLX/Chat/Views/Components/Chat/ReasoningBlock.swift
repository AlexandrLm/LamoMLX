import SwiftUI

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
