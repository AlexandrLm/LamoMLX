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
                HStack(spacing: 7) {
                    Text("Размышления")
                        .font(LAMFont.micro(10.5))
                        .tracking(1.1)
                        .textCase(.uppercase)
                        .foregroundStyle(LAMColor.textSecondary)

                    Text(wordCountLabel)
                        .font(LAMFont.micro(9.5))
                        .foregroundStyle(LAMColor.textTertiary)

                    if isStreaming, isWaitingForAnswer {
                        LAMActivityDots(
                            dotCount: 3,
                            diameter: 2.5,
                            spacing: 2.5
                        )
                        .padding(.leading, 2)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(LAMColor.textTertiary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Скрыть размышления" : "Показать размышления")
            .accessibilityValue(isExpanded ? "развёрнуто" : "свёрнуто")

            if isExpanded {
                HStack(alignment: .top, spacing: 11) {
                    Rectangle()
                        .fill(LAMColor.border)
                        .frame(width: 1)

                    FormattedText(text: text, compact: true, isStreaming: isStreaming)
                        .foregroundStyle(LAMColor.textSecondary)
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
