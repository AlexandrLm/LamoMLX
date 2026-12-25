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
            icon: "bubble.left.and.bubble.right"
        ) {
            SettingsFigures(items: [
                .init(
                    label: String(localized: "Сообщений"), value: LAMFormat.decimal(stats.messageCount)
                ),
                .init(label: String(localized: "Токенов"), value: figure(stats.generatedTokens)),
                .init(label: lastAnswerLabel, value: figure(stats.lastAnswerTokens)),
                .init(label: String(localized: "Инструменты"), value: figure(stats.toolCallCount)),
            ])

            LAMDivider()

            MetricRow(
                label: String(localized: "Максимум ответа, токенов"),
                value: LAMFormat.decimal(maxOutputTokens)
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
                .font(LAMFont.note)
                .foregroundStyle(LAMColor.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var lastAnswerLabel: String {
        stats.lastAnswerTokensAreExact || stats.lastAnswerTokens == nil
            ? String(localized: "Ответ")
            : String(localized: "Ответ ≈")
    }

    private func figure(_ value: Int?) -> String {
        value.map { LAMFormat.decimal($0) } ?? "—"
    }
}
