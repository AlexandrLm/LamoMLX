import SwiftUI

@MainActor
struct SettingsMemoryView: View {
    let model: ChatModel

    private var memory: MemoryController { model.memory }

    var body: some View {
        SettingsScreen(title: "Память") {
            VStack(spacing: 12) {
                heroCard
                controlsCard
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
            await memory.consolidateIfNeeded()
        }
    }

    private var heroCard: some View {
        SettingsHeroCard(
            eyebrow: "Локальная память",
            title: "LAM помнит только то, что вы разрешили",
            summary: memory.settings.isEnabled
                ? "Факты и итоги диалогов ищутся на этом устройстве и добавляются к ответу как данные, а не инструкции."
                : "Память выключена. Чаты работают как раньше, а база не создаёт новых воспоминаний.",
            status: SettingsHeroStatus(
                label: memory.settings.isEnabled ? "включена" : "выключена",
                tint: memory.settings.isEnabled ? LAMColor.signal : LAMColor.textTertiary,
                isActive: memory.settings.isEnabled)
        ) {
            LAMTag(text: "\(memory.stats.active.formatted()) активных")
            LAMTag(text: MetricsFormatter.bytes(Int(memory.stats.databaseBytes)))
        }
    }

    private var controlsCard: some View {
        SettingsCard(
            title: "Политика",
            icon: "switch.2",
            subtitle: memory.isAvailable ? nil : "база недоступна"
        ) {
            Toggle("Включить память", isOn: bool(\.isEnabled))
                .font(LAMFont.body(14))
                .tint(LAMColor.signal)
                .disabled(!memory.isAvailable)

            Text(
                "Выключение останавливает поиск и запись, но не удаляет уже сохранённое. Для удаления откройте «Приватность»."
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

            LAMDivider()

            Toggle("Автоматически извлекать факты", isOn: bool(\.autoExtraction))
                .font(LAMFont.body(14))
                .tint(LAMColor.signal)
                .disabled(!memory.settings.isEnabled)

            Text(
                "После ответа LAM один раз просит модель выделить устойчивые факты. Чувствительные данные отбрасываются."
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

            LAMDivider()

            Toggle("Семантический поиск", isOn: bool(\.semanticRetrieval))
                .font(LAMFont.body(14))
                .tint(LAMColor.signal)
                .disabled(!memory.settings.isEnabled)

            Text(
                "EmbeddingGemma ищет по смыслу. Если модель не скачана или выгружена, используется FTS5 и NaturalLanguage."
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

            Toggle("Резервный NaturalLanguage", isOn: bool(\.naturalLanguageFallback))
                .font(LAMFont.body(14))
                .tint(LAMColor.signal)
                .disabled(!memory.settings.isEnabled)
        }
    }

    private var statsCard: some View {
        SettingsCard(title: "Сейчас", icon: "chart.bar", subtitle: nil) {
            HStack(spacing: 12) {
                metric("Активных", memory.stats.active)
                metric("Фактов", memory.stats.semantic)
                metric("Событий", memory.stats.episodic)
            }

            LAMDivider()

            HStack(spacing: 12) {
                metric("Проверить", memory.stats.needsReview)
                metric("Закреплено", memory.stats.pinned)
                metric("В очереди", memory.stats.pendingJobs)
            }

            Text("Размер базы: \(MetricsFormatter.bytes(Int(memory.stats.databaseBytes)))")
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
        }
    }

    private var navigationCard: some View {
        SettingsCard(title: "Управление", icon: "list.bullet", subtitle: nil) {
            NavigationLink {
                MemoryListView(model: model)
            } label: {
                SettingsMenuRow(
                    icon: "brain",
                    title: "Воспоминания",
                    subtitle: "Просмотр, поиск и редактирование")
            }
            .buttonStyle(.plain)

            LAMDivider()
                .padding(.leading, 50)

            NavigationLink {
                MemoryPrivacyView(model: model)
            } label: {
                SettingsMenuRow(
                    icon: "hand.raised",
                    title: "Приватность",
                    subtitle: "Очистка и чувствительные данные")
            }
            .buttonStyle(.plain)

            LAMDivider()

            Picker("Лимит активных", selection: int(\.maxActiveMemories)) {
                ForEach(MemorySettings.activeLimitOptions, id: \.self) { value in
                    Text("\(value.formatted())").tag(value)
                }
            }
            .font(LAMFont.body(14))

            Picker("Хранить события", selection: int(\.retentionDays)) {
                ForEach(MemorySettings.retentionOptions, id: \.self) { value in
                    Text(value == 0 ? "Бессрочно" : "\(value) дней").tag(value)
                }
            }
            .font(LAMFont.body(14))

            Picker("Бюджет контекста", selection: int(\.retrievalTokenBudget)) {
                ForEach(MemorySettings.tokenBudgetOptions, id: \.self) { value in
                    Text("≈ \(value) токенов").tag(value)
                }
            }
            .font(LAMFont.body(14))

            Picker("Размерность", selection: int(\.embeddingDimensions)) {
                ForEach(MemorySettings.dimensionOptions, id: \.self) { value in
                    Text("\(value)").tag(value)
                }
            }
            .font(LAMFont.body(14))
        }
    }

    private func errorCard(_ error: String) -> some View {
        SettingsCard(title: "Ошибка", icon: "exclamationmark.triangle", subtitle: nil) {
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
