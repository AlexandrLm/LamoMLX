import SwiftUI

// MARK: - Conversation

struct MetricsConversationCard: View {
    let stats: ConversationStats
    let maxOutputTokens: Int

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
                cell(String(localized: "Токенов ≈"), stats.estimatedContextTokens)
                separator
                cell(String(localized: "Свободно"), stats.remainingContextTokens)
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

            if let average = stats.averageSpeed {
                MetricRow(
                    label: String(localized: "Средняя скорость"),
                    value: "\(MetricsFormatter.speed(average)) \(String(localized: "ток/с"))"
                )
            }

            MetricRow(
                label: String(localized: "Максимум ответа, токенов"),
                value: maxOutputTokens.formatted()
            )

            if stats.toolCallCount > 0 {
                MetricRow(
                    label: String(localized: "Вызовов инструментов"),
                    value: stats.toolCallCount.formatted()
                )
            }

            if let reason = stats.lastStopReason {
                MetricRow(
                    label: String(localized: "Остановка"),
                    value: MetricsFormatter.stopReason(reason),
                    valueTint: reason == .length
                        ? LAMColor.warning : LAMColor.textPrimary
                )
            }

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
