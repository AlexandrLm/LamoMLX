import SwiftUI

/// Native grouped settings screen: model library above, generation parameters
/// below. Downloading and deleting happen here; selecting a downloaded model
/// makes it active and, if needed, rebuilds the chat session.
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
            List {
                modelsSection
                systemPromptSection
                generationSection
                benchmarkSection
            }
            .navigationTitle("Настройки")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") {
                            dismiss()
                        }
                    }
                }
                .task {
                    library.refresh()
                }
                .onChange(of: draft) { _, newSettings in
                    model.updateSettings(newSettings)
                }
                .onDisappear {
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
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        #endif
    }

    // MARK: - Models

    private var modelsSection: some View {
        Section {
            if model.isBusy {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(busyLabel)
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)
            }

            ForEach(ModelCatalog.variants) { variant in
                ModelRow(
                    variant: variant,
                    state: library.status(for: variant),
                    isSelected: variant.id == model.variant.id,
                    isSelectionEnabled: canSelect(variant),
                    canDelete: canDelete(variant),
                    canDownload: library.activeDownloadID == nil && !model.isBusy,
                    onSelect: { select(variant) },
                    onDownload: { library.download(variant) },
                    onDelete: {
                        pendingDeletion = variant
                        showsDeleteConfirmation = true
                    }
                )
            }
        } header: {
            Text("Модели")
        } footer: {
            Text(modelsFooter)
        }
    }

    private var busyLabel: String {
        if case .downloading = model.phase {
            return "Скачивание модели…"
        }
        return "Загрузка модели в память…"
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

    private func canDelete(_ variant: ModelVariant) -> Bool {
        library.hasCachedData(variant) && !model.isBusy && !model.isGenerating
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

    private var systemPromptSection: some View {
        Section {
            ZStack(alignment: .topLeading) {
                if draft.systemPrompt.isEmpty {
                    Text("Например: отвечай кратко, дружелюбно и только по-русски.")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $draft.systemPrompt)
                    .font(.callout)
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 132)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }
            .background(
                Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06))
            )

            HStack(spacing: 12) {
                Text("\(draft.systemPrompt.count.formatted()) символов")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()

                Spacer(minLength: 8)

                Button("Вернуть стандартный") {
                    draft.systemPrompt = ModelCatalog.systemPrompt
                }
                .font(.caption.weight(.medium))
                .disabled(draft.systemPrompt == ModelCatalog.systemPrompt)
            }
        } header: {
            Text("Системный промт")
        } footer: {
            Text(
                "Задаёт роль и стиль ответов. Пустое поле отключает системную инструкцию. Изменения применятся после закрытия настроек."
            )
        }
    }

    // MARK: - Generation

    private var generationSection: some View {
        Section {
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

            Stepper(value: $draft.maxTokens, in: 128...4096, step: 128) {
                settingValueRow(
                    "Максимум ответа", value: "\(draft.maxTokens.formatted()) токенов")
            }

            Picker(selection: $draft.contextTokens) {
                ForEach(GenerationSettings.contextOptions, id: \.self) { tokens in
                    Text(contextLabel(tokens)).tag(tokens)
                }
            } label: {
                HStack {
                    Text("Контекст")
                    Spacer()
                }
            }
            .pickerStyle(.menu)

            Button("Сбросить параметры") {
                var reset = GenerationSettings.defaults
                reset.systemPrompt = draft.systemPrompt
                draft = reset
            }
            .font(.callout)
        } header: {
            Text("Генерация")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Изменения применятся после закрытия настроек.")
                Text(
                    "KV-кэш при \(contextLabel(draft.contextTokens)): ≈ \(size(draft.estimatedKVCacheBytes))."
                )
                if draft.contextTokens > 32_768 {
                    Label(
                        "Большой контекст может не поместиться в память телефона.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(.orange)
                }
            }
        }
    }

    private func settingValueRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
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

    private var benchmarkSection: some View {
        Section {
            NavigationLink {
                BenchmarkView(model: model, library: library)
            } label: {
                Label("Бенчмарк моделей", systemImage: "chart.bar.xaxis")
            }
            .disabled(model.isBusy || model.isGenerating)
        } header: {
            Text("Проверка")
        } footer: {
            Text(
                "Сравните скорость, память и качество выбранных квантизаций на коротких заданиях."
            )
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
