import SwiftUI

// MARK: - Conversation

struct MetricsConversationCard: View {
    let stats: ConversationStats

    var body: some View {
        InfoCard(
            title: String(localized: "Диалог"),
            icon: "bubble.left.and.bubble.right",
            padding: MetricsLayout.cardPadding,
            headerSpacing: MetricsLayout.cardHeaderSpacing,
            contentSpacing: MetricsLayout.cardContentSpacing
        ) {
            HStack(alignment: .top, spacing: 8) {
                cell(String(localized: "Сообщений"), stats.messageCount)
                separator
                cell(String(localized: "Символов"), stats.characterCount)
                separator
                cell(String(localized: "Токенов ≈"), stats.estimatedContextTokens)
                separator
                cell(String(localized: "Сгенерировано"), stats.generatedTokens)
            }

            LAMDivider()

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
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(value.formatted())
                .font(.system(.subheadline, design: .monospaced, weight: .semibold))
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
            .frame(width: 0.75, height: 22)
            .padding(.top, 2)
            .accessibilityHidden(true)
    }
}
