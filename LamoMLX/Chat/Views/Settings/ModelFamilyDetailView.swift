import SwiftUI

/// One model family: the precision list first, since that is what people come
/// here to change, then the model card details for anyone who wants them.
/// The navigation title already names the family, so there is no hero.
///
/// Everything is derived from `ModelFamily`, so a new catalog entry renders
/// without per-model layout work.
struct ModelFamilyDetailView: View {
    let family: ModelFamily
    let model: ChatModel
    let library: ModelLibrary

    @State private var pendingDeletion: ModelVariant?
    @State private var showsDeleteConfirmation = false
    @State private var isEditingVariants = false

    var body: some View {
        SettingsScreen(title: family.title) {
            VStack(alignment: .leading, spacing: 12) {
                if model.isBusy {
                    ModelBusyBanner(model: model)
                }

                if let variant = downloadingVariant {
                    ModelDownloadBanner(variant: variant, library: library)
                }

                variantsCard
                aboutCard
            }
            .animation(.easeOut(duration: 0.2), value: downloadingVariant?.id)
            .animation(.easeOut(duration: 0.2), value: model.isBusy)
        }
        .confirmationDialog(
            String(localized: "Удалить модель?"),
            isPresented: $showsDeleteConfirmation,
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { variant in
            Button(String(localized: "Удалить"), role: .destructive) {
                delete(variant)
            }
            Button(String(localized: "Отмена"), role: .cancel) {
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

    // MARK: - Variants

    /// Built on `CardSurface` directly rather than `SettingsCard`: rows run
    /// edge to edge with their own insets, and the header carries the edit
    /// toggle instead of a counter.
    private var variantsCard: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 0) {
                variantsHeader
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 6)

                ForEach(Array(family.variants.enumerated()), id: \.element.id) { index, variant in
                    if index > 0 {
                        LAMDivider()
                            .padding(.leading, 16)
                    }

                    ModelRow(
                        variant: variant,
                        state: library.status(for: variant),
                        isSelected: variant.id == model.variant.id,
                        isEditing: isEditingVariants,
                        isSelectionEnabled: canSelect(variant),
                        canDelete: interactionEnabled
                            && library.hasCachedData(variant),
                        canDownload: canStartDownload,
                        onSelect: { select(variant) },
                        onDownload: { library.download(variant) },
                        onDelete: {
                            pendingDeletion = variant
                            showsDeleteConfirmation = true
                        }
                    )
                }

                if model.isGenerating {
                    LAMDivider()

                    Label(
                        String(localized: "Во время ответа модель не меняется — дождитесь завершения."),
                        systemImage: "hourglass"
                    )
                    .font(.system(.caption))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
        }
        .onChange(of: hasCachedVariants) { _, hasCached in
            if !hasCached {
                isEditingVariants = false
            }
        }
    }

    private var variantsHeader: some View {
        HStack(spacing: 7) {
            sectionTitle(String(localized: "Варианты"))

            SettingsInfoButton(
                help: SettingsHelp(
                    title: String(localized: "Квантование"),
                    text: String(
                        localized: "Меньше бит — меньше памяти и быстрее загрузка; больше бит — выше точность. Для телефона обычно подходит 4-bit."
                    )
                ),
                side: 16
            )

            Spacer(minLength: 8)

            if hasCachedVariants {
                Button(
                    isEditingVariants
                        ? String(localized: "Готово")
                        : String(localized: "Изменить")
                ) {
                    withAnimation(.easeOut(duration: 0.18)) {
                        isEditingVariants.toggle()
                    }
                }
                .font(.system(.subheadline, weight: isEditingVariants ? .semibold : .regular))
                .foregroundStyle(LAMColor.link)
                .buttonStyle(.plain)
            } else {
                Text(String(localized: "\(downloadedCount) из \(family.variants.count)"))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
            }
        }
        .frame(minHeight: 28)
    }

    // MARK: - About

    private var aboutCard: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 14) {
            sectionTitle(String(localized: "О модели"))

            Text(family.summary)
                .font(LAMFont.body(13))
                .foregroundStyle(LAMColor.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            if !family.highlights.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    CardSectionLabel(title: String(localized: "Сильные стороны"))
                    highlights
                }
            }

            if let caveat = family.caveat {
                caveatCallout(caveat)
            }

            if !allFacts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    CardSectionLabel(title: String(localized: "Характеристики"))
                    facts
                }
            }

            HStack {
                Spacer(minLength: 0)
                huggingFaceLink
            }
            }
            .padding(16)
        }
    }

    /// Same face as the variants header, so both cards start alike.
    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(LAMColor.textPrimary)
            .frame(minHeight: 28, alignment: .leading)
    }

    private var huggingFaceLink: some View {
        Link(destination: family.hfURL) {
            HStack(spacing: 5) {
                Text(String(localized: "Карточка на Hugging Face"))

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
            }
        }
        .buttonStyle(LAMSecondaryButtonStyle(compact: true))
        .help(String(localized: "Открыть карточку \(family.title) на Hugging Face"))
        .accessibilityLabel(String(localized: "Открыть \(family.title) на Hugging Face"))
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(family.highlights, id: \.self) { highlight in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(LAMColor.accent)
                        .frame(width: 12)
                        .accessibilityHidden(true)

                    Text(highlight)
                        .font(LAMFont.body(12.5))
                        .foregroundStyle(LAMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func caveatCallout(_ text: String) -> some View {
        LAMBannerShell(role: .warning, cornerRadius: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(LAMColor.warning)
                    .padding(.top, 1)

                Text(text)
                    .font(LAMFont.body(12))
                    .foregroundStyle(LAMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Facts

    /// The model-card facts plus the catalog specs (context, input) that the
    /// card does not already list. Matched by label, so a family that states
    /// its context in `facts` is not shown twice.
    private var allFacts: [ModelFact] {
        var result = family.facts
        let labels = Set(result.map(\.label))
        let specs = [
            ModelFact(label: String(localized: "Параметры"), value: family.parameters),
            ModelFact(label: String(localized: "Контекст"), value: family.context),
            ModelFact(label: String(localized: "Вход"), value: family.capability),
        ]
        for spec in specs where !labels.contains(spec.label) && !spec.value.isEmpty {
            result.append(spec)
        }
        return result
    }

    /// Small tiles: two per row on a phone, more on a wide sheet.
    private var facts: some View {
        LazyVGrid(
            columns: [
                GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .topLeading)
            ],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(allFacts) { fact in
                VStack(alignment: .leading, spacing: 3) {
                    Text(fact.label)
                        .font(LAMFont.micro(9))
                        .tracking(0.6)
                        .textCase(.uppercase)
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)

                    Text(fact.value)
                        .font(LAMFont.body(12))
                        .foregroundStyle(LAMColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LAMColor.surfaceMuted)
                )
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: - State

    private var hasCachedVariants: Bool {
        family.variants.contains { library.hasCachedData($0) }
    }

    private var downloadedCount: Int {
        family.variants.count { library.isDownloaded($0) }
    }

    private var interactionEnabled: Bool {
        !model.isBusy && !model.isGenerating
    }

    private var canStartDownload: Bool {
        library.activeDownloadID == nil && !model.isBusy
    }

    private var downloadingVariant: ModelVariant? {
        family.variants.first { variant in
            if case .downloading = library.status(for: variant) {
                return true
            }
            return false
        }
    }

    private var downloadingProgress: Double? {
        guard let variant = downloadingVariant else { return nil }
        if case .downloading(let progress) = library.status(for: variant) {
            return progress
        }
        return nil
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
                guard !model.isReady else {
                    library.errorMessage =
                        String(localized: "Не удалось выгрузить модель из памяти — файлы не удалены.")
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
        if variant.id == model.variant.id, model.isReady {
            return String(
                localized: "\(variant.title) · \(variant.approximateSize). Модель будет выгружена из памяти, диалог сохранится. Файлы будут удалены из кэша — модель можно скачать снова."
            )
        }
        return String(
            localized: "\(variant.title) · \(variant.approximateSize). Файлы будут удалены из кэша — модель можно скачать снова."
        )
    }
}

#if DEBUG
    #Preview("Модель") {
        NavigationStack {
            ModelFamilyDetailView(
                family: ModelCatalog.families[0],
                model: .preview(),
                library: .preview(
                    downloaded: Set(ModelCatalog.families[0].variants.prefix(2).map(\.id))
                )
            )
        }
    }
#endif
