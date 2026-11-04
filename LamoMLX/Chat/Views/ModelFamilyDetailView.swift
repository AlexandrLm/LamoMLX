import SwiftUI

/// One model family: the MLX download files come first, the Hugging Face model
/// card follows below them.
struct ModelFamilyDetailView: View {
    let family: ModelFamily
    let model: ChatModel
    let library: ModelLibrary

    @State private var pendingDeletion: ModelVariant?
    @State private var showsDeleteConfirmation = false

    var body: some View {
        SettingsScreen(title: family.title) {
            VStack(alignment: .leading, spacing: 10) {
                if model.isBusy {
                    ModelBusyBanner(model: model)
                }

                if let variant = downloadingVariant {
                    ModelDownloadBanner(variant: variant, library: library)
                }

                downloadCard
                infoCard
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

    // MARK: - Downloads

    private var downloadCard: some View {
        SettingsCard(
            title: "Файлы для скачивания",
            icon: "arrow.down.circle",
            subtitle: "\(downloadedCount) / \(family.variants.count)"
        ) {
            VStack(spacing: 2) {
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
        }
    }

    // MARK: - Model card

    private var infoCard: some View {
        SettingsCard(
            title: "О модели",
            icon: "doc.text",
            subtitle: family.author
        ) {
            HStack(spacing: 6) {
                LAMTag(text: family.parameters)
                LAMTag(text: family.context)
                LAMTag(text: family.capability)
            }

            Text(family.summary)
                .font(LAMFont.body(13.5))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            highlights
            facts

            if let caveat = family.caveat {
                Label(caveat, systemImage: "exclamationmark")
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Spacer(minLength: 8)
                huggingFaceLink
            }
        }
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(family.highlights, id: \.self) { highlight in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(LAMColor.signal)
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

    private var huggingFaceLink: some View {
        Link(destination: family.hfURL) {
            HStack(spacing: 4) {
                Text("Карточка на Hugging Face")
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
            }
            .font(LAMFont.micro(9.5))
            .tracking(0.6)
            .foregroundStyle(LAMColor.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay(
                Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Открыть карточку \(family.title) на Hugging Face")
        .accessibilityLabel("Открыть \(family.title) на Hugging Face")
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
