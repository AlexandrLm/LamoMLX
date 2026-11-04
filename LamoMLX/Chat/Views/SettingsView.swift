import SwiftUI

/// Block-based settings screen: model library, system prompt, generation
/// parameters and benchmark live in separate cards. Downloads, selection and
/// deletion keep their existing behavior.
struct SettingsView: View {
    let model: ChatModel
    let library: ModelLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var draft: GenerationSettings
    @State private var pendingDeletion: ModelVariant?
    @State private var showsDeleteConfirmation = false

    init(model: ChatModel, library: ModelLibrary) {
        self.model = model
        self.library = library
        _draft = State(initialValue: model.settings)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    modelsSection
                    systemPromptCard
                    generationCard
                    benchmarkCard

                    Text(
                        "Изменения сохраняются автоматически и применяются к следующему ответу."
                    )
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Color.screenBackground.ignoresSafeArea())
            .navigationTitle("Настройки")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                #if os(iOS)
                    .toolbarBackground(LAMColor.background, for: .navigationBar)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") {
                            dismiss()
                        }
                        .font(LAMFont.label(13))
                        .tint(LAMColor.textPrimary)
                    }
                }
                .task {
                    library.refresh()
                }
                .onChange(of: draft) { _, newSettings in
                    model.updateSettings(newSettings)
                }
                .onDisappear {
                    model.flushSettingsSave()
                    model.applySettingsIfNeeded()
                }
                .onChange(of: model.phase) { _, phase in
                    if phase == .ready {
                        library.refresh()
                    }
                }
                .onChange(of: showsDeleteConfirmation) { _, isPresented in
                    if !isPresented {
                        pendingDeletion = nil
                    }
                }
                .confirmationDialog(
                    "Удалить модель?",
                    isPresented: $showsDeleteConfirmation,
                    titleVisibility: .visible,
                    presenting: pendingDeletion
                ) { variant in
                    Button("Удалить", role: .destructive) {
                        delete(variant)
                    }
                    Button("Отмена", role: .cancel) {
                        pendingDeletion = nil
                    }
                } message: { variant in
                    Text(deleteMessage(for: variant))
                }
                .alert("Не получилось", isPresented: errorBinding) {
                    Button("OK", role: .cancel) {
                        library.clearError()
                    }
                } message: {
                    Text(library.errorMessage ?? "Неизвестная ошибка.")
                }
        }
        #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(LAMColor.background)
        #endif
    }

    // MARK: - Models

    private var downloadedCount: Int {
        ModelCatalog.variants.filter { library.isDownloaded($0) }.count
    }

    private var modelsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Модели")
                    .font(LAMFont.label(14))
                    .foregroundStyle(LAMColor.textPrimary)
                Spacer(minLength: 8)
                Text("\(downloadedCount) / \(ModelCatalog.variants.count)")
                    .font(LAMFont.micro())
                    .foregroundStyle(LAMColor.textTertiary)
            }
            .padding(.horizontal, 4)

            if model.isBusy {
                HStack(spacing: 9) {
                    LAMActivityDots(active: true)
                    Text(busyLabel)
                        .font(LAMFont.mono(10.5))
                        .foregroundStyle(LAMColor.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LAMColor.surfaceMuted)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(LAMColor.border, lineWidth: 0.75)
                )
            }

            if let id = library.activeDownloadID,
                let variant = ModelCatalog.variants.first(where: { $0.id == id })
            {
                HStack(spacing: 9) {
                    LAMActivityDots(active: true)
                    Text("Скачивается \(variant.shortTitle)…")
                        .font(LAMFont.mono(10.5))
                        .foregroundStyle(LAMColor.textSecondary)
                    Spacer(minLength: 8)
                    Button("Отменить") {
                        library.cancelDownload()
                    }
                    .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LAMColor.surfaceMuted)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(LAMColor.border, lineWidth: 0.75)
                )
            }

            ForEach(ModelCatalog.families) { family in
                ModelFamilyCard(
                    family: family,
                    library: library,
                    selectedVariantID: model.variant.id,
                    canStartDownload: canStartDownload,
                    interactionEnabled: interactionEnabled,
                    onSelect: { select($0) },
                    onDownload: { library.download($0) },
                    onDelete: { variant in
                        pendingDeletion = variant
                        showsDeleteConfirmation = true
                    }
                )
            }

            Text(modelsFooter)
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private var interactionEnabled: Bool {
        !model.isBusy && !model.isGenerating
    }

    private var canStartDownload: Bool {
        library.activeDownloadID == nil && !model.isBusy
    }

    private var busyLabel: String {
        if model.isSwitchingVariant {
            return "Переключаю модель…"
        }
        if model.isLoadingConversation {
            return "Открываю чат…"
        }
        if model.settingsApplyTask != nil {
            return "Применяю настройки…"
        }
        if case .downloading = model.phase {
            return "Скачивание модели…"
        }
        if case .loading = model.phase {
            return "Загрузка модели в память…"
        }
        return "Подготовка модели…"
    }

    private var modelsFooter: String {
        if model.isBusy {
            return "Дождитесь завершения загрузки — после этого модель будет готова."
        }

        if let id = library.activeDownloadID,
            let variant = ModelCatalog.variants.first(where: { $0.id == id })
        {
            return
                "Скачивается \(variant.title). Экран можно закрыть — загрузка продолжится, прогресс останется здесь."
        }

        return
            "Скачанные модели работают офлайн. Удаление активной модели выгрузит её из памяти, диалог сохранится."
    }

    private func canSelect(_ variant: ModelVariant) -> Bool {
        library.isDownloaded(variant)
            && variant.id != model.variant.id
            && !model.isGenerating
            && !model.isBusy
    }

    private func select(_ variant: ModelVariant) {
        guard canSelect(variant) else { return }
        Task {
            await model.activateVariant(variant)
        }
    }

    private func delete(_ variant: ModelVariant) {
        pendingDeletion = nil

        Task {
            // A loaded checkpoint is memory-mapped from its files. Unload it
            // first so deleting the cache cannot pull files out from under it.
            if variant.id == model.variant.id, model.isReady {
                await model.releaseModel()
                // The weights are memory-mapped from these files; deleting them
                // while the model is still loaded can crash the app.
                guard !model.isReady else {
                    library.errorMessage =
                        "Не удалось выгрузить модель из памяти — файлы не удалены."
                    return
                }
            }

            do {
                try library.delete(variant)
            } catch {
                library.errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteMessage(for variant: ModelVariant) -> String {
        let unloadNote =
            variant.id == model.variant.id && model.isReady
            ? "Модель будет выгружена из памяти, диалог сохранится. "
            : ""
        return
            "\(variant.title) · \(variant.approximateSize). \(unloadNote)Файлы будут удалены из кэша — модель можно скачать снова."
    }

    // MARK: - System prompt

    private var systemPromptCard: some View {
        SettingsCard(
            title: "Системный промт",
            icon: "text.bubble",
            subtitle: "\(draft.systemPrompt.count.formatted()) символов"
        ) {
            ZStack(alignment: .topLeading) {
                if draft.systemPrompt.isEmpty {
                    Text("Например: отвечай кратко, дружелюбно и только по-русски.")
                        .font(LAMFont.body(14))
                        .foregroundStyle(LAMColor.textTertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $draft.systemPrompt)
                    .font(LAMFont.body(14))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 108)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LAMColor.surfaceMuted)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(LAMColor.border, lineWidth: 0.75)
            )

            HStack(spacing: 12) {
                Text("Пустое поле отключает инструкцию")
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textTertiary)

                Spacer(minLength: 8)

                Button("Вернуть стандартный") {
                    draft.systemPrompt = ModelCatalog.systemPrompt
                }
                .font(LAMFont.label(11))
                .disabled(draft.systemPrompt == ModelCatalog.systemPrompt)
                .help("Вернуть стандартный системный промт")
            }
        }
    }

    // MARK: - Generation

    private var generationCard: some View {
        SettingsCard(
            title: "Генерация",
            icon: "slider.horizontal.3",
            subtitle: "\(draft.contextTokens / 1024)K контекст"
        ) {
            CardSectionLabel(title: "Сэмплинг")

            SliderRow(
                title: "Температура",
                valueText: decimal(draft.temperature),
                value: temperatureBinding,
                range: 0...2,
                step: 0.05
            )

            Stepper(value: $draft.topK, in: 0...100, step: 10) {
                settingValueRow("Top-k", value: "\(draft.topK)")
            }

            SliderRow(
                title: "Top-p",
                valueText: decimal(draft.topP),
                value: topPBinding,
                range: 0.1...1,
                step: 0.05
            )

            SliderRow(
                title: "Штраф за повторы",
                valueText: decimal(draft.repetitionPenalty),
                value: repetitionBinding,
                range: 1...1.5,
                step: 0.05
            )

            LAMDivider()
                .padding(.vertical, 6)

            CardSectionLabel(title: "Ответ")

            Stepper(
                value: $draft.maxTokens,
                in: 128...GenerationSettings.maxOutputTokens(for: draft.contextTokens),
                step: 128
            ) {
                settingValueRow(
                    "Максимум ответа",
                    value: "\(draft.maxTokens.formatted()) токенов"
                )
            }

            HStack {
                Text("Контекст")
                Spacer(minLength: 8)
                Picker(
                    "Контекст",
                    selection: Binding(
                        get: { draft.contextTokens },
                        set: { tokens in
                            draft.contextTokens = tokens
                            draft.maxTokens = min(
                                draft.maxTokens,
                                GenerationSettings.maxOutputTokens(for: tokens))
                        }
                    )
                ) {
                    ForEach(contextOptions, id: \.self) { tokens in
                        Text(contextLabel(tokens)).tag(tokens)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            LAMDivider()
                .padding(.vertical, 6)

            HStack(spacing: 8) {
                Label(
                    "KV-кэш ≈ \(size(draft.estimatedKVCacheBytes))",
                    systemImage: "memorychip"
                )
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                Button("Сбросить") {
                    var reset = GenerationSettings.defaults
                    reset.systemPrompt = draft.systemPrompt
                    draft = reset
                }
                .font(LAMFont.label(11))
            }

            if let memoryWarning {
                Label(memoryWarning, systemImage: "exclamationmark")
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.warning)
            }
        }
    }

    private func settingValueRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .font(LAMFont.body(14))
    }

    private var temperatureBinding: Binding<Double> {
        Binding(
            get: { Double(draft.temperature) },
            set: { draft.temperature = Float($0) }
        )
    }

    private var topPBinding: Binding<Double> {
        Binding(
            get: { Double(draft.topP) },
            set: { draft.topP = Float($0) }
        )
    }

    private var repetitionBinding: Binding<Double> {
        Binding(
            get: { Double(draft.repetitionPenalty) },
            set: { draft.repetitionPenalty = Float($0) }
        )
    }

    private func decimal(_ value: Float) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1)))
    }

    private var contextOptions: [Int] {
        #if os(iOS)
            // 131K/262K KV-cache does not fit phones or most iPads.
            return GenerationSettings.contextOptions.filter { $0 <= 65_536 }
        #else
            return GenerationSettings.contextOptions
        #endif
    }

    private var memoryWarning: String? {
        let total = draft.estimatedKVCacheBytes + model.variant.weightsBytes
        let physical = Int(ProcessInfo.processInfo.physicalMemory)
        if physical > 0, total > physical / 2 {
            return
                "Веса и KV-кэш ≈ \(size(total)) — больше половины памяти устройства (\(size(physical))). Приложение может быть остановлено системой."
        }
        if draft.estimatedKVCacheBytes > 1_500_000_000 {
            return
                "KV-кэш займёт примерно \(size(draft.estimatedKVCacheBytes)) — на телефоне это может закончиться нехваткой памяти."
        }
        return nil
    }

    private func contextLabel(_ tokens: Int) -> String {
        "\(tokens / 1024)K токенов"
    }

    private func size(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: Int64(bytes))
    }

    // MARK: - Benchmark

    private var benchmarkCard: some View {
        SettingsCard(title: "Проверка", icon: "chart.bar.xaxis") {
            NavigationLink {
                BenchmarkView(model: model, library: library)
            } label: {
                HStack(spacing: 12) {
                    LAMIconTile(systemName: "chart.bar.xaxis")

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Бенчмарк моделей")
                            .font(LAMFont.body(14))
                            .foregroundStyle(LAMColor.textPrimary)
                        Text("Скорость, память и качество")
                            .font(LAMFont.mono(10))
                            .foregroundStyle(LAMColor.textTertiary)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(LAMColor.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy || model.isGenerating)
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { library.errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    library.clearError()
                }
            }
        )
    }
}
