import Foundation
import SwiftUI

/// Model library index: a compact storage and state summary, then the two
/// families as comparable tiles. Files and the model card live one level
/// deeper.
struct SettingsModelsView: View {
    let model: ChatModel
    let library: ModelLibrary

    private let columns = [
        GridItem(.adaptive(minimum: 270), spacing: 10, alignment: .top)
    ]

    var body: some View {
        SettingsScreen(title: String(localized: "Модели")) {
            VStack(alignment: .leading, spacing: 10) {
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

                LazyVGrid(columns: columns, spacing: 10) {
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
            }
        }
    }

    // MARK: - Hero

    /// One compact strip: what is installed, how much space it takes and the
    /// current phase. The long explanation lives behind the question mark.
    private var hero: some View {
        let phase = ModelPhaseStyle(
            phase: model.phase,
            isGenerating: model.isGenerating
        )

        return CardSurface(cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Text(String(localized: "Библиотека"))
                            .font(.system(.caption2, design: .monospaced, weight: .medium))
                            .tracking(1.2)
                            .textCase(.uppercase)
                            .foregroundStyle(LAMColor.textTertiary)

                        SettingsInfoButton(
                            help: SettingsHelp(
                                title: String(localized: "Библиотека"),
                                text: String(
                                    localized: "Скачанные чекпойнты работают офлайн. Для телефона выбирайте 4-bit: точность растёт, но вместе с ней растёт и память."
                                )
                            ),
                            side: 16
                        )
                    }

                    Spacer(minLength: 8)

                    ModelPhasePill(style: phase)
                        .layoutPriority(1)
                }

                HStack(alignment: .center, spacing: 12) {
                    LAMIconTile(systemName: "square.stack.3d.up", side: 42)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "Модели на устройстве"))
                            .font(.system(.title3, weight: .semibold))
                            .foregroundStyle(LAMColor.textPrimary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(storageLabel)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(LAMColor.textTertiary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }

                    Spacer(minLength: 0)
                }
            }
            .padding(16)
        }
    }

    private var storageLabel: String {
        String(
            localized: "Скачано \(downloadedCount) из \(ModelCatalog.variants.count)"
        )
            + " · \(librarySizeLabel)"
    }

    private var sectionHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            CardSectionLabel(title: String(localized: "Семейства"))

            SettingsInfoButton(
                help: SettingsHelp(
                    title: String(localized: "Семейства"),
                    text: modelsFooter
                ),
                side: 16
            )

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
