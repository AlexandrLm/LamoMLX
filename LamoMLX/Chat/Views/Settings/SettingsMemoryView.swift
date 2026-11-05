import SwiftUI

@MainActor
struct SettingsMemoryView: View {
    let model: ChatModel

    private var memory: MemoryController { model.memory }

    var body: some View {
        SettingsScreen(title: String(localized: "Память")) {
            VStack(spacing: 12) {
                heroCard
                controlsCard
                historyCard
                statsCard
                navigationCard
                MemoryModelCard(model: model)
                if let error = memory.lastError {
                    errorCard(error)
                }
            }
        }
        .task {
            await memory.refreshStats()
            await memory.backfillHistory()
            await memory.consolidateIfNeeded()
        }
    }

    private var heroCard: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Локальная память"),
            title: String(localized: "LAM помнит только то, что вы разрешили"),
            summary: memory.settings.isEnabled
                ? String(localized: "LAM ищет и факты, и фрагменты прошлых диалогов на этом устройстве и добавляет их к ответу как данные, а не инструкции.")
                : String(localized: "Память выключена. Чаты работают как раньше, а база не создаёт новых воспоминаний."),
            status: SettingsHeroStatus(
                label: memory.settings.isEnabled ? String(localized: "включена") : String(localized: "выключена"),
                tint: memory.settings.isEnabled ? LAMColor.accent : LAMColor.textTertiary,
                isActive: memory.settings.isEnabled)
        ) {
            LAMTag(text: String(localized: "\(memory.stats.active) активных"))
            LAMTag(text: MetricsFormatter.bytes(Int(memory.stats.databaseBytes)))
        }
    }

    private var controlsCard: some View {
        SettingsCard(
            title: String(localized: "Политика"),
            icon: "switch.2",
            subtitle: memory.isAvailable ? nil : String(localized: "база недоступна")
        ) {
            Toggle(String(localized: "Включить память"), isOn: bool(\.isEnabled))
                .font(LAMFont.body(14))
                .tint(LAMColor.accent)
                .disabled(!memory.isAvailable)

            Text(
                String(localized: "Выключение останавливает поиск и запись, но не удаляет уже сохранённое. Для удаления откройте «Приватность».")
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

            LAMDivider()

            Toggle(String(localized: "Автоматически извлекать факты"), isOn: bool(\.autoExtraction))
                .font(LAMFont.body(14))
                .tint(LAMColor.accent)
                .disabled(!memory.settings.isEnabled)

            Text(
                String(localized: "После ответа LAM один раз просит модель выделить устойчивые факты. Чувствительные данные отбрасываются.")
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

            LAMDivider()

            Toggle(String(localized: "Семантический поиск"), isOn: bool(\.semanticRetrieval))
                .font(LAMFont.body(14))
                .tint(LAMColor.accent)
                .disabled(!memory.settings.isEnabled)

            Text(
                String(localized: "EmbeddingGemma ищет по смыслу. Если модель не скачана или выгружена, используется FTS5 и NaturalLanguage.")
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

            Toggle(String(localized: "Резервный NaturalLanguage"), isOn: bool(\.naturalLanguageFallback))
                .font(LAMFont.body(14))
                .tint(LAMColor.accent)
                .disabled(!memory.settings.isEnabled)

            LAMDivider()

            Toggle(String(localized: "Индексировать прошлые диалоги"), isOn: bool(\.indexHistory))
                .font(LAMFont.body(14))
                .tint(LAMColor.accent)
                .disabled(!memory.settings.isEnabled)

            Text(
                String(
                    localized: "Каждый успешный ответ сохраняется как локальный фрагмент диалога без вызова LLM. По нему можно найти даже одну короткую сессию."
                )
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

            Toggle(String(localized: "Искать в прошлых диалогах"), isOn: bool(\.historyRetrieval))
                .font(LAMFont.body(14))
                .tint(LAMColor.accent)
                .disabled(!memory.settings.isEnabled || !memory.settings.indexHistory)
        }
    }

    private var historyCard: some View {
        SettingsCard(
            title: String(localized: "История"),
            icon: "clock.arrow.circlepath",
            subtitle: String(localized: "\(memory.stats.chunks) фрагментов")
        ) {
            Text(
                String(
                    localized: "Индекс содержит \(memory.stats.indexedConversations) чатов. Он хранится только на устройстве и удаляется вместе с чатом или очисткой памяти."
                )
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            Button {
                Task { _ = await memory.backfillHistory(force: true) }
            } label: {
                Label(
                    memory.isWorking ? String(localized: "Индексирую…") : String(localized: "Проиндексировать историю"),
                    systemImage: "arrow.triangle.2.circlepath")
                    .font(LAMFont.label(13))
                    .foregroundStyle(LAMColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(
                memory.isWorking || !memory.isAvailable
                    || !memory.settings.isEnabled
                    || !memory.settings.indexHistory)

            Text(
                String(localized: "Повторный запуск не создаёт дубликаты: фрагменты дедуплицируются по сообщениям.")
            )
            .font(LAMFont.micro(9))
            .foregroundStyle(LAMColor.textTertiary)
        }
    }

    private var statsCard: some View {
        SettingsCard(title: String(localized: "Сейчас"), icon: "chart.bar", subtitle: nil) {
            HStack(spacing: 12) {
                metric(String(localized: "Активных"), memory.stats.active)
                metric(String(localized: "Фактов"), memory.stats.semantic)
                metric(String(localized: "Событий"), memory.stats.episodic)
            }

            LAMDivider()

            HStack(spacing: 12) {
                metric(String(localized: "Проверить"), memory.stats.needsReview)
                metric(String(localized: "Закреплено"), memory.stats.pinned)
                metric(String(localized: "В очереди"), memory.stats.pendingJobs)
            }

            LAMDivider()

            HStack(spacing: 12) {
                metric(String(localized: "Фрагментов"), memory.stats.chunks)
                metric(String(localized: "Чатов"), memory.stats.indexedConversations)
                metric(String(localized: "Источников"), memory.stats.total)
            }

            Text(String(localized: "Размер базы: \(MetricsFormatter.bytes(Int(memory.stats.databaseBytes)))"))
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
        }
    }

    private var navigationCard: some View {
        SettingsCard(title: String(localized: "Управление"), icon: "list.bullet", subtitle: nil) {
            NavigationLink {
                MemoryListView(model: model)
            } label: {
                SettingsMenuRow(
                    icon: "brain",
                    title: String(localized: "Воспоминания"),
                    subtitle: String(localized: "Просмотр, поиск и редактирование"))
            }
            .buttonStyle(.plain)

            LAMDivider()
                .padding(.leading, 50)

            NavigationLink {
                MemoryPrivacyView(model: model)
            } label: {
                SettingsMenuRow(
                    icon: "hand.raised",
                    title: String(localized: "Приватность"),
                    subtitle: String(localized: "Очистка и чувствительные данные"))
            }
            .buttonStyle(.plain)

            LAMDivider()

            Picker(String(localized: "Лимит активных"), selection: int(\.maxActiveMemories)) {
                ForEach(MemorySettings.activeLimitOptions, id: \.self) { value in
                    Text("\(value.formatted())").tag(value)
                }
            }
            .font(LAMFont.body(14))

            Picker(String(localized: "Хранить события"), selection: int(\.retentionDays)) {
                ForEach(MemorySettings.retentionOptions, id: \.self) { value in
                    Text(value == 0 ? String(localized: "Бессрочно") : String(localized: "\(value) дней")).tag(value)
                }
            }
            .font(LAMFont.body(14))

            Picker(String(localized: "Бюджет контекста"), selection: int(\.retrievalTokenBudget)) {
                ForEach(MemorySettings.tokenBudgetOptions, id: \.self) { value in
                    Text(String(localized: "≈ \(value) токенов")).tag(value)
                }
            }
            .font(LAMFont.body(14))

            Picker(String(localized: "Размерность"), selection: int(\.embeddingDimensions)) {
                ForEach(MemorySettings.dimensionOptions, id: \.self) { value in
                    Text("\(value)").tag(value)
                }
            }
            .font(LAMFont.body(14))
        }
    }

    private func errorCard(_ error: String) -> some View {
        SettingsCard(title: String(localized: "Ошибка"), icon: "exclamationmark.triangle", subtitle: nil) {
            Text(error)
                .font(LAMFont.mono(10.5))
                .foregroundStyle(LAMColor.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func metric(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(LAMFont.micro(9))
                .tracking(0.8)
                .foregroundStyle(LAMColor.textTertiary)
            Text(value.formatted())
                .font(.system(.title3, design: .monospaced, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bool(
        _ keyPath: WritableKeyPath<MemorySettings, Bool>
    ) -> Binding<Bool> {
        Binding(
            get: { memory.settings[keyPath: keyPath] },
            set: { value in
                var settings = memory.settings
                settings[keyPath: keyPath] = value
                memory.updateSettings(settings)
            }
        )
    }

    private func int(
        _ keyPath: WritableKeyPath<MemorySettings, Int>
    ) -> Binding<Int> {
        Binding(
            get: { memory.settings[keyPath: keyPath] },
            set: { value in
                var settings = memory.settings
                settings[keyPath: keyPath] = value
                memory.updateSettings(settings)
            }
        )
    }
}
