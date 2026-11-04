import SwiftUI

/// Model library index: both families as tappable tiles. The download files
/// and the Hugging Face model card live on the family screen.
struct SettingsModelsView: View {
    let model: ChatModel
    let library: ModelLibrary

    private let columns = [
        GridItem(.adaptive(minimum: 270), spacing: 12, alignment: .top)
    ]

    var body: some View {
        SettingsScreen(title: "Модели") {
            VStack(alignment: .leading, spacing: 10) {
                CardSectionLabel(
                    title:
                        "Скачано \(downloadedCount) из \(ModelCatalog.variants.count)"
                )
                .padding(.horizontal, 4)

                if model.isBusy {
                    ModelBusyBanner(model: model)
                }

                if let id = library.activeDownloadID,
                    let variant = ModelCatalog.variants.first(where: { $0.id == id })
                {
                    ModelDownloadBanner(variant: variant, library: library)
                }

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
                            "Открыть описание модели и файлы для скачивания"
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

    private var downloadedCount: Int {
        ModelCatalog.variants.count { library.isDownloaded($0) }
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
}
