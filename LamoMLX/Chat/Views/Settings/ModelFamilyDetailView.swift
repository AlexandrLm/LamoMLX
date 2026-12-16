import SwiftUI

/// One model family: compact summary header, quantization list, and concise
/// model card details without repeating the title or specs.
struct ModelFamilyDetailView: View {
    let family: ModelFamily
    let model: ChatModel
    let library: ModelLibrary

    @State private var pendingDeletion: ModelVariant?
    @State private var showsDeleteConfirmation = false

    var body: some View {
        SettingsScreen(title: family.title) {
            VStack(alignment: .leading, spacing: 12) {
                headerStrip

                if model.isBusy {
                    ModelBusyBanner(model: model)
                }

                if let variant = downloadingVariant {
                    ModelDownloadBanner(variant: variant, library: library)
                }

                variantsCard
                aboutCard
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

    // MARK: - Header

    private var headerStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HFAvatarBadge(author: family.author, side: 14)

                Text(family.author)
                    .font(LAMFont.micro(10))
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textSecondary)

                Text("·")
                    .foregroundStyle(LAMColor.textTertiary)

                Text("\(family.parameters) · \(family.context) · \(family.capability)")
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 8)

                if let status = headerStatus {
                    LAMBadge(
                        text: status.label,
                        tint: status.isActive ? LAMColor.textPrimary : status.tint,
                        fill: status.isActive ? .tinted(LAMColor.accent) : .solid(LAMColor.surfaceMuted),
                        borderTint: status.isActive ? LAMColor.accent.opacity(0.30) : LAMColor.border,
                        leading: .dot(status.isActive ? LAMColor.accent : LAMColor.textTertiary),
                        size: .compact
                    )
                }
            }

            Text(family.tagline)
                .font(LAMFont.body(13))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private func downloadStatus(_ progress: Double) -> SettingsHeroStatus {
        SettingsHeroStatus(
            label: String(
                localized:
                    "Скачивание \(LAMFormat.percent(progress))"
            ),
            tint: LAMColor.textPrimary,
            isActive: true
        )
    }

    private var headerStatus: SettingsHeroStatus? {
        if model.variant.familyID == family.id {
            switch model.phase {
            case .downloading(let progress):
                return downloadStatus(progress)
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
            case .ready, .idle:
                return nil
            }
        }

        if let progress = downloadingProgress {
            return downloadStatus(progress)
        }

        return nil
    }

    // MARK: - Variants

    private var variantsCard: some View {
        SettingsCard(
            title: String(localized: "Варианты"),
            icon: "square.stack.3d.up",
            subtitle: String(localized: "\(downloadedCount) из \(family.variants.count)"),
            info: SettingsHelp(
                title: String(localized: "Квантование"),
                text: String(
                    localized: "Меньше бит — меньше памяти и быстрее загрузка; больше бит — выше точность. Для телефона обычно подходит 4-bit."
                )
            )
        ) {
            VStack(spacing: 0) {
                ForEach(Array(family.variants.enumerated()), id: \.element.id) { index, variant in
                    if index > 0 {
                        LAMDivider()
                            .padding(.leading, 36)
                    }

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
                    .contextMenu {
                        if interactionEnabled,
                            library.isDownloaded(variant),
                            variant.id != model.variant.id
                        {
                            Button {
                                select(variant)
                            } label: {
                                Label(
                                    String(localized: "Выбрать"),
                                    systemImage: "checkmark.circle")
                            }
                        }

                        if canStartDownload, !library.hasCachedData(variant) {
                            Button {
                                library.download(variant)
                            } label: {
                                Label(
                                    String(localized: "Скачать"),
                                    systemImage: "arrow.down.circle")
                            }
                        }

                        if library.hasCachedData(variant) {
                            Button(role: .destructive) {
                                pendingDeletion = variant
                                showsDeleteConfirmation = true
                            } label: {
                                Label(
                                    String(localized: "Удалить"),
                                    systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, -6)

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
            subtitle: nil
        ) {
            Text(family.summary)
                .font(LAMFont.body(12.5))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                CardSectionLabel(title: String(localized: "Сильные стороны"))
                highlights
            }

            if let caveat = family.caveat {
                caveatCallout(caveat)
            }

            if !filteredFacts.isEmpty {
                LAMDivider()
                facts
            }

            HStack(spacing: 8) {
                Spacer(minLength: 8)
                huggingFaceLink
            }
        }
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(family.highlights, id: \.self) { highlight in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(LAMColor.accent)
                        .frame(width: 4, height: 4)
                        .accessibilityHidden(true)

                    Text(highlight)
                        .font(LAMFont.body(12))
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
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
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

    // MARK: - Facts

    private var filteredFacts: [ModelFact] {
        family.facts.filter { $0.value != family.parameters }
    }

    /// Two compact columns on a wide sheet, one on a phone.
    private var facts: some View {
        LazyVGrid(
            columns: [
                GridItem(.adaptive(minimum: 220), spacing: 14, alignment: .leading)
            ],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(filteredFacts) { fact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.label)
                        .font(LAMFont.mono(9))
                        .tracking(0.6)
                        .textCase(.uppercase)
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)

                    Text(fact.value)
                        .font(LAMFont.body(11.5))
                        .foregroundStyle(LAMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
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
