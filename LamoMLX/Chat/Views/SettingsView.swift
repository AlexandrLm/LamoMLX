import SwiftUI

/// Native grouped settings screen: model library above, generation parameters
/// below. Downloading and deleting happen here; selecting a downloaded model
/// makes it active and, if needed, rebuilds the chat session.
struct SettingsView: View {
    let model: ChatModel
    let library: ModelLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var pendingDeletion: ModelVariant?
    @State private var showsDeleteConfirmation = false

    var body: some View {
        NavigationStack {
            List {
                modelsSection
                generationSection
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

    // MARK: - Generation

    private var generationSection: some View {
        Section {
            SettingRow(
                label: "Температура",
                value: decimal(GenerationSettings.temperature)
            )
            SettingRow(label: "Top-k", value: GenerationSettings.topK.formatted())
            SettingRow(
                label: "Top-p",
                value: decimal(GenerationSettings.topP)
            )
            SettingRow(
                label: "Штраф за повторы",
                value: decimal(GenerationSettings.repetitionPenalty)
            )
            SettingRow(
                label: "Максимум ответа",
                value: "\(GenerationSettings.maxTokens.formatted()) токенов"
            )
            SettingRow(
                label: "Контекст",
                value: "\(ModelCatalog.maxContextTokens.formatted()) токенов"
            )
        } header: {
            Text("Генерация")
        } footer: {
            Text("Параметры одинаковы для всех моделей.")
        }
    }

    private func decimal(_ value: Float) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1)))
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

// MARK: - Rows

private struct ModelRow: View {
    let variant: ModelVariant
    let state: ModelLibrary.ModelState
    let isSelected: Bool
    let isSelectionEnabled: Bool
    let canDelete: Bool
    let canDownload: Bool
    let onSelect: () -> Void
    let onDownload: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if isSelectionEnabled {
                    onSelect()
                }
            } label: {
                HStack(spacing: 12) {
                    indicator
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(variant.title)
                            .font(.body)
                            .foregroundStyle(.primary)

                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if case .downloading(let progress) = state {
                            ProgressView(value: progress)
                                .tint(.accentColor)
                                .frame(maxWidth: 190)
                                .padding(.top, 2)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            action
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private var indicator: some View {
        if isDownloaded {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(
                    isSelected ? Color.accentColor : Color.secondary.opacity(0.55)
                )
        } else {
            Image(systemName: "circle.dashed")
                .font(.title3)
                .foregroundStyle(.quaternary)
        }
    }

    @ViewBuilder
    private var action: some View {
        if case .downloading = state {
            Text(percentLabel)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        } else if isDownloaded {
            deleteButton
        } else if case .partial = state {
            HStack(spacing: 2) {
                downloadButton
                deleteButton
            }
        } else {
            downloadButton
        }
    }

    private var downloadButton: some View {
        Button {
            onDownload()
        } label: {
            Image(systemName: "arrow.down.circle")
                .font(.title3)
                .foregroundStyle(
                    canDownload ? Color.accentColor : Color.secondary.opacity(0.35)
                )
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canDownload)
        .accessibilityLabel("Скачать \(variant.title)")
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            onDelete()
        } label: {
            Image(systemName: "trash")
                .font(.body)
                .foregroundStyle(
                    canDelete ? Color.red : Color.secondary.opacity(0.35)
                )
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canDelete)
        .accessibilityLabel("Удалить \(variant.title)")
    }

    private var isDownloaded: Bool {
        if case .downloaded = state {
            return true
        }
        return false
    }

    private var subtitle: String {
        switch state {
        case .notDownloaded:
            "\(variant.approximateSize) · не скачано"
        case .downloading(let progress):
            "\(variant.approximateSize) · \(Int(progress * 100))%"
        case .downloaded:
            "\(variant.approximateSize) · скачано"
        case .partial:
            "\(variant.approximateSize) · частично"
        }
    }

    private var percentLabel: String {
        if case .downloading(let progress) = state {
            return "\(Int(progress * 100))%"
        }
        return ""
    }
}

private struct SettingRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label)

            Spacer(minLength: 0)

            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }
}
