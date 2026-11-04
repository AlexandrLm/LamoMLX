import SwiftUI

/// Model library screen: downloads, selection and deletion. The behavior is
/// the same as before; only the layout moved off the settings index.
struct SettingsModelsView: View {
    let model: ChatModel
    let library: ModelLibrary

    @State private var pendingDeletion: ModelVariant?
    @State private var showsDeleteConfirmation = false

    var body: some View {
        SettingsScreen(title: "Модели") {
            VStack(alignment: .leading, spacing: 10) {
                CardSectionLabel(
                    title:
                        "Скачано \(downloadedCount) из \(ModelCatalog.variants.count)"
                )
                .padding(.horizontal, 4)

                if model.isBusy {
                    busyBanner
                }

                if let id = library.activeDownloadID,
                    let variant = ModelCatalog.variants.first(where: { $0.id == id })
                {
                    downloadBanner(for: variant)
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
        .onChange(of: showsDeleteConfirmation) { _, isPresented in
            if !isPresented {
                pendingDeletion = nil
            }
        }
    }

    // MARK: - Banners

    private var busyBanner: some View {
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

    private func downloadBanner(for variant: ModelVariant) -> some View {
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

    // MARK: - State

    private var downloadedCount: Int {
        ModelCatalog.variants.count { library.isDownloaded($0) }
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

    // MARK: - Actions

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
}
