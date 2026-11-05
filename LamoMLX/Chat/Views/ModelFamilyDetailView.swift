import SwiftUI

/// One model family: choose a quantization first, then read the model card.
/// The active checkpoint and the next action stay visible on every row.
struct ModelFamilyDetailView: View {
    let family: ModelFamily
    let model: ChatModel
    let library: ModelLibrary

    @State private var pendingDeletion: ModelVariant?
    @State private var showsDeleteConfirmation = false

    var body: some View {
        SettingsScreen(title: family.title) {
            VStack(alignment: .leading, spacing: 12) {
                hero

                if model.isBusy {
                    ModelBusyBanner(model: model)
                }

                if let variant = downloadingVariant {
                    ModelDownloadBanner(variant: variant, library: library)
                }

                variantsCard
                aboutCard
                factsCard
            }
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

    // MARK: - Hero

    private var hero: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Семейство"),
            title: family.title,
            summary: family.tagline,
            status: heroStatus
        ) {
            LAMTag(text: family.parameters)
                .fixedSize()
            LAMTag(text: family.context)
                .fixedSize()
            LAMTag(text: family.capability)
                .fixedSize()
            LAMTag(text: variantCountLabel)
                .fixedSize()
        }
    }

    private var heroStatus: SettingsHeroStatus {
        if model.variant.familyID == family.id {
            switch model.phase {
            case .downloading(let progress):
                return SettingsHeroStatus(
                    label: String(
                        localized:
                            "Скачивание \(progress.formatted(.percent.precision(.fractionLength(0))))"
                    ),
                    tint: LAMColor.textPrimary,
                    isActive: true
                )
            case .loading:
                return SettingsHeroStatus(
                    label: String(localized: "Загрузка"),
                    tint: LAMColor.textPrimary,
                    isActive: true
                )
            case .failed:
                return SettingsHeroStatus(
                    label: String(localized: "Ошибка"),
                    tint: LAMColor.danger
                )
            case .ready:
                return SettingsHeroStatus(
                    label: String(localized: "Активна · \(model.variant.shortTitle)"),
                    tint: LAMColor.textPrimary,
                    isActive: true
                )
            case .idle:
                return SettingsHeroStatus(
                    label: String(localized: "Выбрана · \(model.variant.shortTitle)"),
                    tint: LAMColor.textSecondary
                )
            }
        }

        if let progress = downloadingProgress {
            return SettingsHeroStatus(
                label: String(
                    localized:
                        "Скачивание \(progress.formatted(.percent.precision(.fractionLength(0))))"
                ),
                tint: LAMColor.textPrimary,
                isActive: true
            )
        }

        if downloadedCount > 0 {
            return SettingsHeroStatus(
                label: String(localized: "Скачано \(downloadedCount) из \(family.variants.count)"),
                tint: LAMColor.textSecondary
            )
        }

        return SettingsHeroStatus(
            label: String(localized: "Не скачана"),
            tint: LAMColor.textTertiary
        )
    }

    private var variantCountLabel: String {
        String(localized: "\(family.variants.count) вариантов")
    }

    // MARK: - Variants

    private var variantsCard: some View {
        SettingsCard(
            title: String(localized: "Варианты модели"),
            icon: "square.stack.3d.up",
            subtitle: String(localized: "\(downloadedCount) из \(family.variants.count)")
        ) {
            Text(
                String(localized: "Меньше бит — меньше памяти и быстрее загрузка; больше бит — выше точность. Для телефона обычно подходит 4-bit.")
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                ForEach(family.variants) { variant in
                    ModelRow(
                        variant: variant,
                        state: library.status(for: variant),
                        isSelected: variant.id == model.variant.id,
                        isSelectionEnabled: interactionEnabled
                            && library.isDownloaded(variant)
                            && variant.id != model.variant.id,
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
            }

            if model.isGenerating {
                Label(
                    String(localized: "Во время ответа модель не меняется — дождитесь завершения."),
                    systemImage: "hourglass"
                )
                .font(LAMFont.mono(9.5))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - About

    private var aboutCard: some View {
        SettingsCard(
            title: String(localized: "О модели"),
            icon: "doc.text",
            subtitle: family.author
        ) {
            Text(family.summary)
                .font(LAMFont.body(13.5))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 9) {
                CardSectionLabel(title: String(localized: "Сильные стороны"))
                highlights
            }

            if let caveat = family.caveat {
                caveatCallout(caveat)
            }

            HStack(spacing: 8) {
                Spacer(minLength: 8)
                huggingFaceLink
            }
        }
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(family.highlights, id: \.self) { highlight in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(LAMColor.accent)
                        .frame(width: 4, height: 4)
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
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(LAMColor.warning)
                .padding(.top, 1)

            Text(text)
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LAMColor.warning.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    LAMColor.warning.opacity(0.22),
                    lineWidth: 0.75
                )
        )
    }

    private var huggingFaceLink: some View {
        Link(destination: family.hfURL) {
            HStack(spacing: 5) {
                Text(String(localized: "Карточка на Hugging Face"))
                    .font(LAMFont.label(11))

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(LAMColor.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(LAMColor.surfaceMuted))
            .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Открыть карточку \(family.title) на Hugging Face"))
        .accessibilityLabel(String(localized: "Открыть \(family.title) на Hugging Face"))
    }

    // MARK: - Facts

    private var factsCard: some View {
        SettingsCard(
            title: String(localized: "Характеристики"),
            icon: "list.bullet.rectangle"
        ) {
            facts
        }
    }

    private var facts: some View {
        VStack(spacing: 0) {
            ForEach(Array(family.facts.enumerated()), id: \.element.id) {
                index, fact in
                if index > 0 {
                    LAMDivider()
                }

                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(fact.label)
                        .font(LAMFont.mono(9.5))
                        .tracking(0.6)
                        .textCase(.uppercase)
                        .foregroundStyle(LAMColor.textTertiary)
                        .frame(width: 88, alignment: .leading)

                    Text(fact.value)
                        .font(LAMFont.body(11.5))
                        .foregroundStyle(LAMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 7)
            }
        }
        .padding(.horizontal, 12)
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
