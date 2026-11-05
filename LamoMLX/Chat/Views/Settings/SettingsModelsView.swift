import Foundation
import SwiftUI

/// Model library index: what is installed and how much space it takes, then
/// the two families as comparable tiles. Files and the model card live one
/// level deeper.
struct SettingsModelsView: View {
    let model: ChatModel
    let library: ModelLibrary

    private let columns = [
        GridItem(.adaptive(minimum: 270), spacing: 12, alignment: .top)
    ]

    var body: some View {
        SettingsScreen(title: String(localized: "Модели")) {
            VStack(alignment: .leading, spacing: 12) {
                hero

                if model.isBusy {
                    ModelBusyBanner(model: model)
                }

                if let id = library.activeDownloadID,
                    let variant = ModelCatalog.variants.first(where: { $0.id == id })
                {
                    ModelDownloadBanner(variant: variant, library: library)
                }

                sectionHeader

                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(ModelCatalog.families) { family in
                        NavigationLink {
                            ModelFamilyDetailView(
                                family: family,
                                model: model,
                                library: library
                            )
                        } label: {
                            ModelFamilyTile(
                                family: family,
                                library: library,
                                activeVariantID: model.variant.id
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(
                            String(localized: "Открыть описание модели, варианты и файлы для скачивания")
                        )
                    }
                }

                Text(modelsFooter)
                    .font(LAMFont.mono(10))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        let phase = ModelPhaseStyle(
            phase: model.phase,
            isGenerating: model.isGenerating
        )

        return SettingsHeroCard(
            eyebrow: String(localized: "Библиотека"),
            title: String(localized: "Модели на устройстве"),
            summary:
                String(localized: "Скачанные чекпойнты работают офлайн. Для телефона выбирайте 4-bit: точность растёт, но вместе с ней растёт и память."),
            status: SettingsHeroStatus(
                label: activeModelLabel,
                tint: phase.isActive || model.isReady
                    ? LAMColor.textPrimary : LAMColor.textSecondary,
                isActive: phase.isActive || model.isReady
            )
        ) {
            LAMTag(
                text:
                    String(localized: "Скачано \(downloadedCount) из \(ModelCatalog.variants.count)")
            )
            .fixedSize()

            LAMTag(text: librarySizeLabel)
                .fixedSize()
        }
    }

    private var activeModelLabel: String {
        if model.isReady {
            return String(localized: "Активна · \(model.variant.shortTitle)")
        }

        switch model.phase {
        case .downloading(let progress):
            return String(
                localized:
                    "Скачивание \(progress.formatted(.percent.precision(.fractionLength(0))))"
            )
        case .loading:
            return String(localized: "Загрузка")
        case .failed:
            return String(localized: "Ошибка")
        case .idle, .ready:
            return String(localized: "Не загружена")
        }
    }

    private var sectionHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            CardSectionLabel(title: String(localized: "Семейства"))

            Spacer(minLength: 8)

            Text(familyCountLabel)
                .font(LAMFont.micro(9))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Storage

    private var downloadedCount: Int {
        ModelCatalog.variants.count { library.isDownloaded($0) }
    }

    private var downloadedBytes: Int {
        ModelCatalog.variants.reduce(0) { total, variant in
            total + (library.isDownloaded(variant) ? variant.weightsBytes : 0)
        }
    }

    private var librarySizeLabel: String {
        guard downloadedBytes > 0 else { return String(localized: "пусто") }
        return "≈ \(size(downloadedBytes))"
    }

    private var familyCountLabel: String {
        String(localized: "\(ModelCatalog.families.count) семейств")
    }

    private func size(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: Int64(bytes))
    }

    private var modelsFooter: String {
        if library.activeDownloadID != nil {
            return
                String(localized: "Скачивание можно прервать кнопкой «Отменить»; уже полученные файлы останутся в кэше, и следующий запуск продолжит с них.")
        }

        return
            String(localized: "Скачанные модели работают офлайн. Удаление активной модели выгрузит её из памяти — диалог сохранится.")
    }
}
