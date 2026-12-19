import SwiftUI

/// Настройки блокнота и дополнительные модели: эмбеддинги, переранжировщик
/// и OCR. Всё скачивается только по нажатию. Оформление — как у остальных
/// экранов настроек: герой, карточки и строки из общего набора.
struct NotebookSettingsView: View {
    @Bindable var notebooks: NotebookController

    var body: some View {
        NavigationStack {
            SettingsScreen(title: String(localized: "Настройки блокнота")) {
                VStack(spacing: 14) {
                    hero
                    answersCard
                    modelCard
                    optionalModelsSection
                    footer
                }
            }
            .sheetCloseToolbar()
        }
    }

    // MARK: - Hero

    private var hero: some View {
        let variant = notebooks.chat.variant
        let profile = notebooks.profile
        let budget = budget(for: variant, profile: profile)
        let generalKnowledge = allowsGeneralKnowledge

        return SettingsHeroCard(
            icon: "books.vertical",
            title: String(localized: "Блокнот"),
            summary: String(
                localized:
                    "Блокнот использует модель из чата. Если все отмеченные источники помещаются в окно, модель читает их целиком; иначе — найденные фрагменты. Окно подбирается по памяти устройства и скорости модели."
            ),
            status: notebooks.current == nil
                ? nil
                : SettingsHeroStatus(
                    label: generalKnowledge
                        ? String(localized: "С общими знаниями")
                        : String(localized: "Только по источникам"),
                    tint: generalKnowledge ? LAMColor.textPrimary : LAMColor.textTertiary,
                    isActive: generalKnowledge
                )
        ) {
            LAMTag(text: variant.title)
                .fixedSize()
            LAMTag(text: tokens(budget.contextTokens))
                .fixedSize()
        }
    }

    // MARK: - Answers

    private var answersCard: some View {
        SettingsCard(
            title: String(localized: "Ответы"),
            icon: "text.bubble",
            info: SettingsHelp(
                title: String(localized: "Ответы"),
                text: String(
                    localized:
                        "Без общих знаний модель отвечает только по источникам и честно говорит, если ответа в них нет. Конспекты в фоне пишет загруженная модель; на iPhone — только при зарядке."
                )
            ),
            spacing: 8,
            verticalPadding: 12
        ) {
            SettingsToggleRow(
                title: String(localized: "Дополнять общими знаниями"),
                isOn: generalKnowledgeBinding,
                help: SettingsHelp(
                    title: String(localized: "Дополнять общими знаниями"),
                    text: String(
                        localized:
                            "Без общих знаний модель отвечает только по источникам и честно говорит, если ответа в них нет. С ними она может добавить знания из обучения и прямо сказать, что эта часть ответа не из документов."
                    )
                ),
                isEnabled: notebooks.current != nil
            )

            if notebooks.current == nil {
                note(String(localized: "Откройте блокнот, чтобы менять его поведение."))
            }

            LAMDivider()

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

            if notebooks.isRerankerDownloaded {
                LAMDivider()

                SettingsToggleRow(
                    title: String(localized: "Переранжировать фрагменты"),
                    isOn: $notebooks.rerankerEnabled,
                    help: SettingsHelp(
                        title: String(localized: "Переранжирование"),
                        text: String(
                            localized:
                                "Qwen3-Reranker перечитывает найденные фрагменты вместе с вопросом. Работает, только если модель скачана."
                        )
                    )
                )
            }
        }
    }

    // MARK: - Model

    private var modelCard: some View {
        let variant = notebooks.chat.variant
        let profile = notebooks.profile
        let budget = budget(for: variant, profile: profile)

        return SettingsCard(
            title: String(localized: "Модель ответов"),
            icon: "cpu",
            info: SettingsHelp(
                title: String(localized: "Модель блокнота"),
                text: String(
                    localized:
                        "Блокноты отвечают той же моделью, что и чат, — второй экземпляр в памяти не нужен. Окно подбирается по памяти устройства и измеренной скорости модели; если отмеченные источники помещаются, модель читает их целиком."
                )
            )
        ) {
            HStack(spacing: 10) {
                if let family = ModelCatalog.family(for: variant) {
                    HFAvatarBadge(author: family.author, side: 28)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(variant.title)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(tierLabel(profile.tier))
                        .font(.system(.caption))
                        .foregroundStyle(LAMColor.textSecondary)
                }

                Spacer(minLength: 8)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 140), spacing: 8, alignment: .topLeading)],
                alignment: .leading, spacing: 8
            ) {
                SettingsFactTile(
                    label: String(localized: "Окно"),
                    value: tokens(budget.contextTokens))
                SettingsFactTile(
                    label: String(localized: "Целиком до"),
                    value: tokens(budget.fullModeTokens))
                SettingsFactTile(
                    label: String(localized: "Фрагментов"),
                    value: "\(profile.maxPassages)")
                SettingsFactTile(
                    label: String(localized: "Страницы-картинки"),
                    value: profile.pageImages > 0
                        ? "\(profile.pageImages)" : String(localized: "нет"))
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
            }
        }
    }

    // MARK: - Optional models

    private var optionalModelsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardSectionHeader(title: String(localized: "Дополнительные модели")) {
                Text(String(localized: "по желанию"))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 250), spacing: 10, alignment: .top)],
                alignment: .leading,
                spacing: 10
            ) {
                ForEach(CompanionModel.allCases) { companion in
                    CompanionModelCard(companion: companion, library: notebooks.library)
                }
            }

            note(
                String(
                    localized:
                        "Без них блокнот работает на системном поиске и распознавании Apple. Модели общие для всех блокнотов; удалить их можно здесь или в «Настройки → Хранилище»."
                )
            )
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 10) {
            LAMDivider()

            LAMWordmark(dotSize: 2.4, spacing: 2.2)

            Text(
                String(
                    localized:
                        "Изменения сохраняются автоматически и применяются к следующему ответу."
                )
            )
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(LAMColor.textTertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }

    // MARK: - Helpers

    private var allowsGeneralKnowledge: Bool {
        notebooks.current?.allowsGeneralKnowledge ?? false
    }

    private var generalKnowledgeBinding: Binding<Bool> {
        Binding(
            get: { notebooks.current?.allowsGeneralKnowledge ?? false },
            set: { notebooks.setAllowsGeneralKnowledge($0) }
        )
    }

    private func budget(
        for variant: ModelVariant, profile: NotebookModelProfile
    ) -> NotebookBudget {
        NotebookBudget.make(
            variant: variant, profile: profile, thinking: false,
            prefillTokensPerSecond: PrefillSpeedStore.speed(for: variant.id),
            extraResidentBytes: 0)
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

    private func note(_ text: String) -> some View {
        Text(text)
            .font(LAMFont.mono(9.5))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
    #Preview("Настройки блокнота") {
        let model = ChatModel.preview()
        let library = ModelLibrary.preview(downloaded: [])
        NotebookSettingsView(
            notebooks: NotebookController(chat: model, library: library)
        )
    }
#endif
