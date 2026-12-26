import SwiftUI

/// Totals of the open chat.
struct MetricsConversationCard: View {
    let stats: ConversationStats

    var body: some View {
        InfoCard(
            title: String(localized: "Этот чат"),
            icon: "bubble.left.and.bubble.right"
        ) {
            SettingsFigures(items: items)
        }
    }

    private var items: [SettingsFigures.Item] {
        var items: [SettingsFigures.Item] = [
            .init(label: String(localized: "Сообщений"), value: LAMFormat.decimal(stats.messageCount)),
            .init(label: String(localized: "Токенов"), value: LAMFormat.decimal(stats.generatedTokens)),
        ]
        if stats.toolCallCount > 0 {
            items.append(
                .init(
                    label: String(localized: "Инструменты"),
                    value: LAMFormat.decimal(stats.toolCallCount)))
        }
        if stats.answerSeconds > 0 {
            items.append(
                .init(
                    label: String(localized: "Время ответов"),
                    value: MetricsFormatter.seconds(stats.answerSeconds)))
        }
        return items
    }
}
