import SwiftUI

/// The model that answers in notebooks and how much of the sources it can
/// read. The same section stands in the app settings and in a notebook.
struct NotebookModelSection: View {
    let notebooks: NotebookController

    private var variant: ModelVariant { notebooks.chat.variant }

    var body: some View {
        let profile = notebooks.profile
        let budget = NotebookBudget.make(
            variant: variant, profile: profile, thinking: false,
            prefillTokensPerSecond: PrefillSpeedStore.speed(for: variant.id))

        SettingsSectionLabel(
            title: String(localized: "Модель ответов"),
            help: SettingsHelp(
                title: String(localized: "Модель блокнота"),
                text: String(
                    localized:
                        "Блокноты отвечают той же моделью, что и чат, — второй экземпляр в памяти не нужен. Окно подбирается по памяти устройства и измеренной скорости модели; если отмеченные источники помещаются, модель читает их целиком."
                )
            )
        )

        SettingsGroup {
            NavigationLink {
                SettingsModelsView(model: notebooks.chat, library: notebooks.library)
            } label: {
                HStack(spacing: 12) {
                    if let family = ModelCatalog.family(for: variant) {
                        HFAvatarBadge(author: family.author, side: 32)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(variant.title)
                            .font(LAMFont.rowTitle)
                            .foregroundStyle(LAMColor.textPrimary)
                        Text(tierLabel(profile.tier))
                            .font(LAMFont.note)
                            .foregroundStyle(LAMColor.textSecondary)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    LAMDisclosureIndicator()
                }
                .settingsLinkLabel()
            }
            .buttonStyle(.lamRow)
            .accessibilityHint(String(localized: "Открыть библиотеку моделей"))

            SettingsRow {
                SettingsFigures(items: [
                    .init(label: String(localized: "Окно"), value: tokens(budget.contextTokens)),
                    .init(
                        label: String(localized: "Целиком до"),
                        value: profile.allowsFullMode
                            ? tokens(budget.fullModeTokens) : String(localized: "нет")),
                    .init(label: String(localized: "Фрагментов"), value: "\(profile.maxPassages)"),
                    .init(
                        label: String(localized: "Страницы-картинки"),
                        value: profile.pageImages > 0
                            ? "\(profile.pageImages)" : String(localized: "нет")),
                ])
            }
        }

        if variant.isSystem {
            SystemModelNotice()
                .padding(.top, 12)
        }

        if profile.limitedRussian {
            LAMBanner(
                role: .info,
                message: String(
                    localized:
                        "Карточка модели заявляет только английский и китайский: по-русски она отвечает, но хуже моделей Qwen3.5 и LFM3."
                ),
                icon: "character.bubble"
            )
            .padding(.top, 12)
        }
    }

    private func tierLabel(_ tier: NotebookModelProfile.Tier) -> String {
        switch tier {
        case .large: String(localized: "Крупная: лучшие обзоры и сравнения")
        case .medium: String(localized: "Средняя: точные ответы на фактические вопросы")
        case .small: String(localized: "Маленькая: только по найденным фрагментам")
        }
    }

    private func tokens(_ value: Int) -> String {
        String(localized: "\(LAMFormat.compactCount(value)) ток.")
    }
}

/// Switches that apply to every notebook.
struct NotebookBehaviourRows: View {
    @Bindable var notebooks: NotebookController

    var body: some View {
        SettingsToggleRow(
            title: String(localized: "Конспекты в фоне"),
            isOn: $notebooks.backgroundGuidesEnabled,
            help: SettingsHelp(
                title: String(localized: "Конспекты в фоне"),
                text: String(
                    localized:
                        "Загруженная модель пишет конспект, темы и вопросы для каждого источника, пока вы не задаёте вопросов. На iPhone — только на зарядке и без режима энергосбережения."
                )
            )
        )

        SettingsToggleRow(
            title: String(localized: "Переранжировать фрагменты"),
            isOn: $notebooks.rerankerEnabled,
            help: SettingsHelp(
                title: String(localized: "Переранжирование"),
                text: String(
                    localized:
                        "Qwen3-Reranker перечитывает найденные фрагменты вместе с вопросом. Работает, только если модель скачана."
                )
            ),
            isEnabled: notebooks.isRerankerDownloaded
        )
    }
}
