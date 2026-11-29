import SwiftUI

@MainActor
struct SettingsMemoryView: View {
    let model: ChatModel
    @State private var health: MemoryHealth?

    private var memory: MemoryController { model.memory }

    var body: some View {
        SettingsScreen(title: String(localized: "Память")) {
            VStack(spacing: 10) {
                heroCard
                storageCard
                statsCard
                if let health {
                    healthCard(health)
                }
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
            health = await memory.health()
        }
    }

    private var heroCard: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Локальный архив"),
            title: String(localized: "LAM сохраняет историю, но не подмешивает её в ответы"),
            summary: String(
                localized: "Каждый успешный ответ и извлечённые факты остаются на устройстве вместе с эмбеддингами. В промпт они не попадают: доступ к архиву открывает инструмент поиска, когда модель сама его вызовет."
            ),
            status: SettingsHeroStatus(
                label: memory.isAvailable
                    ? String(localized: "хранится локально")
                    : String(localized: "недоступна"),
                tint: memory.isAvailable ? LAMColor.accent : LAMColor.textTertiary,
                isActive: memory.isAvailable)
        ) {
            LAMTag(text: String(localized: "\(memory.stats.active) фактов"))
            LAMTag(text: MetricsFormatter.bytes(Int(memory.stats.databaseBytes)))
        }
    }

    private var storageCard: some View {
        SettingsCard(
            title: String(localized: "Индекс"),
            icon: "internaldrive",
            subtitle: String(localized: "\(memory.stats.chunks) фрагментов"),
            info: SettingsHelp(
                title: String(localized: "Индекс диалогов"),
                text: String(
                    localized: "Индекс содержит \(memory.stats.indexedConversations) чатов. Новые ответы сохраняются автоматически; кнопка ниже добирает то, что уже есть в истории."
                )
                    + " "
                    + String(localized: "Повторный запуск не создаёт дубликаты: фрагменты дедуплицируются по сообщениям.")
            )
        ) {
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
            .disabled(memory.isWorking || !memory.isAvailable)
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
                metric(String(localized: "Всего"), memory.stats.total)
            }

            Text(String(localized: "Размер базы: \(MetricsFormatter.bytes(Int(memory.stats.databaseBytes)))"))
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)

            if memory.stats.failedJobs > 0 {
                Label(
                    String(
                        localized:
                            "Не удалось обработать \(memory.stats.failedJobs) задач памяти."
                    ),
                    systemImage: "exclamationmark.triangle")
                    .font(LAMFont.micro(9))
                    .foregroundStyle(LAMColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func healthCard(_ health: MemoryHealth) -> some View {
        SettingsCard(
            title: String(localized: "Диагностика"),
            icon: "stethoscope",
            subtitle: nil
        ) {
            HStack(spacing: 12) {
                metric(String(localized: "В очереди"), health.pendingJobs)
                metric(String(localized: "Ошибка"), health.failedJobs)
            }

            LAMDivider()

            Text(
                String(
                    localized:
                        "Поиск: \(searchModeLabel(health.embeddingMode, reason: health.keywordReason))")
            )
                .font(LAMFont.mono(10.5))
                .foregroundStyle(LAMColor.textSecondary)

            Text(String(localized: "Устаревшие векторы: \(health.staleVectors)"))
                .font(LAMFont.mono(10.5))
                .foregroundStyle(health.staleVectors > 0 ? LAMColor.warning : LAMColor.textSecondary)

            if let last = health.lastSearch {
                Text(String(localized: "Последний поиск: \(modeLabel(last.mode))"))
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(LAMColor.textSecondary)
                Text(String(localized: "Кандидатов: \((last.keywordCandidates + last.vectorCandidates).formatted())"))
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                Text(String(localized: "Выбрано: \(last.selected.formatted())"))
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
            }
        }
    }

    private func modeLabel(_ mode: MemoryEmbeddingMode) -> String {
        switch mode {
        case .embeddingGemma: "EmbeddingGemma"
        case .naturalLanguage: "NaturalLanguage"
        case .keywordOnly: "FTS5"
        case .unavailable: "—"
        }
    }

    private func searchModeLabel(
        _ mode: MemoryEmbeddingMode,
        reason: MemoryKeywordReason?
    ) -> String {
        switch mode {
        case .embeddingGemma, .naturalLanguage:
            String(localized: "гибридный")
        case .keywordOnly:
            if let reason {
                String(localized: "по ключевым словам (\(keywordReasonLabel(reason)))")
            } else {
                String(localized: "по ключевым словам")
            }
        case .unavailable:
            String(localized: "недоступен")
        }
    }

    private func keywordReasonLabel(_ reason: MemoryKeywordReason) -> String {
        switch reason {
        case .notDownloaded: String(localized: "модель не скачана")
        case .notLoaded: String(localized: "модель не загружена")
        case .loadFailed: String(localized: "ошибка загрузки")
        case .lowMemory: String(localized: "мало памяти")
        case .disabled: String(localized: "отключён")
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
