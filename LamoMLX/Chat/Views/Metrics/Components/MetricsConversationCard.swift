import SwiftUI

// MARK: - Conversation

/// Totals for the open chat. Context size, free tokens and speed already
/// live in the hero and the resources card, so they are not repeated here.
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
                cell(String(localized: "Сгенерировано"), stats.generatedTokens)
                separator
                cell(lastAnswerLabel, stats.lastAnswerTokens)
                separator
                cell(String(localized: "Инструменты"), stats.toolCallCount)
            }

            LAMDivider()

            MetricRow(
                label: String(localized: "Максимум ответа, токенов"),
                value: maxOutputTokens.formatted()
            )

            if let perPass = stats.lastDraftTokensPerPass {
                MetricRow(
                    label: String(localized: "Ускоритель, токенов за проход"),
                    value: LAMFormat.decimal(perPass)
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
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var lastAnswerLabel: String {
        stats.lastAnswerTokensAreExact || stats.lastAnswerTokens == nil
            ? String(localized: "Последний ответ")
            : String(localized: "Последний ответ ≈")
    }

    private func cell(_ label: String, _ value: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(value.map { $0.formatted() } ?? "—")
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
