import SwiftUI

/// Whether the model thinks before answering. Every catalog family has a
/// reasoning channel; turning it off answers sooner and saves tokens, which
/// matters most on a phone and in short factual chats.
struct GenerationReasoningCard: View {
    @Binding var draft: GenerationSettings
    let variant: ModelVariant

    var body: some View {
        SettingsCard(
            title: String(localized: "Рассуждения"),
            icon: "brain",
            spacing: 8,
            verticalPadding: 12
        ) {
            SettingsToggleRow(
                title: String(localized: "Думать перед ответом"),
                isOn: $draft.thinkingEnabled,
                help: SettingsHelp(
                    title: String(localized: "Рассуждения"),
                    text: String(
                        localized:
                            "Модель сначала пишет ход мысли (блок «Размышления»), потом ответ. Точнее на задачах и коде, но первый токен ответа появляется позже. Выключено — модель отвечает сразу."
                    )
                )
            )

            Text(note)
                .font(.system(.caption))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var note: String {
        if draft.thinkingEnabled {
            return String(
                localized:
                    "Ответ на простой вопрос может занять в несколько раз больше токенов. Блокноты включают рассуждения сами — только для сравнений на крупных моделях."
            )
        }
        return String(
            localized:
                "Модель отвечает сразу, без блока «Размышления». Для сложных задач включите обратно."
        )
    }
}
