import SwiftUI

/// Settings → Notebooks: app-wide notebook behaviour, the model notebooks
/// answer with and their helper models. Per-notebook switches stay in the
/// notebook's own settings.
struct SettingsNotebooksView: View {
    let model: ChatModel
    let library: ModelLibrary
    @Bindable var notebooks: NotebookController

    var body: some View {
        SettingsScreen(title: String(localized: "Блокноты")) {
            VStack(spacing: 14) {
                modelCard
                behaviourCard
                companionsCard
            }
        }
        .task { library.refresh() }
    }

    // MARK: - Model

    private var modelCard: some View {
        let variant = model.variant
        let profile = NotebookModelProfile.profile(for: variant)
        let budget = NotebookBudget.make(
            variant: variant, profile: profile, thinking: false,
            prefillTokensPerSecond: PrefillSpeedStore.speed(for: variant.id))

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
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink {
                    SettingsModelsView(model: model, library: library)
                } label: {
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
                        Text(String(localized: "Сменить"))
                            .font(.system(.footnote, weight: .medium))
                            .foregroundStyle(LAMColor.link)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 140), spacing: 8, alignment: .topLeading)],
                    alignment: .leading, spacing: 8
                ) {
                    fact(String(localized: "Окно"), tokens(budget.contextTokens))
                    fact(String(localized: "Целиком до"), tokens(budget.fullModeTokens))
                    fact(String(localized: "Фрагментов"), "\(profile.maxPassages)")
                    fact(
                        String(localized: "Страницы-картинки"),
                        profile.pageImages > 0 ? "\(profile.pageImages)" : String(localized: "нет"))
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
    }

    private func tierLabel(_ tier: NotebookModelProfile.Tier) -> String {
        switch tier {
        case .large: String(localized: "Крупная: лучшие обзоры и сравнения")
        case .medium: String(localized: "Средняя: точные ответы на фактические вопросы")
        case .small: String(localized: "Маленькая: только по найденным фрагментам")
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(LAMFont.micro(9))
                .tracking(0.6)
                .textCase(.uppercase)
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
            Text(value)
                .font(LAMFont.body(12))
                .foregroundStyle(LAMColor.textPrimary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .accessibilityElement(children: .combine)
    }

    private func tokens(_ value: Int) -> String {
        String(localized: "\(LAMFormat.compactCount(value)) ток.")
    }

    // MARK: - Behaviour

    private var behaviourCard: some View {
        SettingsCard(
            title: String(localized: "Поведение"),
            icon: "switch.2"
        ) {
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
                ),
                isEnabled: notebooks.isRerankerDownloaded
            )
        }
    }

    // MARK: - Companions

    private var companionsCard: some View {
        SettingsCard(
            title: String(localized: "Дополнительные модели"),
            icon: "puzzlepiece.extension",
            subtitle: String(localized: "по желанию")
        ) {
            VStack(spacing: 0) {
                ForEach(Array(CompanionModel.allCases.enumerated()), id: \.element) { index, companion in
                    if index > 0 { LAMDivider() }
                    CompanionModelRow(companion: companion, library: library)
                }
            }
        }
    }
}
