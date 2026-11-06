import SwiftUI

// MARK: - Conversation

struct MetricsConversationCard: View {
    let stats: ConversationStats

    var body: some View {
        InfoCard(
            title: String(localized: "Диалог"),
            icon: "bubble.left.and.bubble.right"
        ) {
            HStack(alignment: .top, spacing: 10) {
                cell(String(localized: "Сообщений"), stats.messageCount)
                separator
                cell(String(localized: "Символов"), stats.characterCount)
                separator
                cell(String(localized: "Токенов ≈"), stats.estimatedContextTokens)
                separator
                cell(String(localized: "Сгенерировано"), stats.generatedTokens)
            }
            .padding(.vertical, 1)

            LAMDivider()
                .padding(.vertical, 2)

            if let tokens = stats.lastAnswerTokens, tokens > 0 {
                MetricRow(
                    label: stats.lastAnswerTokensAreExact
                        ? String(localized: "Последний ответ")
                        : String(localized: "Последний ответ ≈"),
                    value: tokens.formatted()
                )
            }

            MetricRow(
                label: String(localized: "Системный промпт"),
                value: stats.promptCharacterCount > 0
                    ? String(localized: "\(stats.promptCharacterCount) символов")
                    : String(localized: "не задан")
            )

            if stats.lastStopReason == .length {
                Label(
                    String(localized: "Ответ оборван по лимиту токенов"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.warning)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func cell(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(value.formatted())
                .font(.system(.title3, design: .monospaced, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var separator: some View {
        Rectangle()
            .fill(LAMColor.border)
            .frame(width: 0.75, height: 26)
            .padding(.top, 2)
            .accessibilityHidden(true)
    }
}
