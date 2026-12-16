import Foundation
import SwiftUI

/// Model library index: compact storage bar, search and capability filters,
/// and a scalable grid of model families.
struct SettingsModelsView: View {
    let model: ChatModel
    let library: ModelLibrary

    @State private var searchQuery = ""
    @State private var filter: FamilyFilter = .all

    private let columns = [
        GridItem(.adaptive(minimum: 270), spacing: 10, alignment: .top)
    ]

    private enum FamilyFilter: String, CaseIterable, Identifiable {
        case all
        case downloaded
        case text
        case vision

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: String(localized: "Все")
            case .downloaded: String(localized: "Скачанные")
            case .text: String(localized: "Текст")
            case .vision: String(localized: "Зрение")
            }
        }
    }

    var body: some View {
        SettingsScreen(title: String(localized: "Модели")) {
            VStack(alignment: .leading, spacing: 12) {
                statusBar
                searchAndFilters

                if model.isBusy {
                    ModelBusyBanner(model: model)
                }

                if let id = library.activeDownloadID,
                    let variant = ModelCatalog.variants.first(where: { $0.id == id })
                {
                    ModelDownloadBanner(variant: variant, library: library)
                }

                if filteredFamilies.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(filteredFamilies) { family in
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
                            .buttonStyle(
                                LAMPressableStyle(
                                    shape: .rounded(LAMRadius.card),
                                    highlight: LAMColor.surfaceMuted.opacity(0.45),
                                    scale: 0.985,
                                    pressedOpacity: 0.96
                                )
                            )
                            .accessibilityHint(
                                String(localized: "Открыть описание модели, варианты и файлы для скачивания")
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - Top bar

    private var statusBar: some View {
        let phase = ModelPhaseStyle(
            phase: model.phase,
            isGenerating: model.isGenerating
        )

        return HStack(spacing: 8) {
            Text(storageLabel)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            SettingsInfoButton(
                help: SettingsHelp(
                    title: String(localized: "Библиотека моделей"),
                    text: modelsFooter
                ),
                side: 16
            )

            Spacer(minLength: 8)

            ModelPhasePill(style: phase)
                .layoutPriority(1)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Search & Filters

    private var searchAndFilters: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LAMColor.textTertiary)

                TextField(
                    String(localized: "Поиск модели или автора…"),
                    text: $searchQuery
                )
                .textFieldStyle(.plain)
                .font(LAMFont.body(13.5))
                .autocorrectionDisabled()
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                #endif

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(LAMColor.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Очистить поиск"))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .lamSurface(
                RoundedRectangle(cornerRadius: 12, style: .continuous),
                fill: LAMColor.surface,
                border: LAMColor.border
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FamilyFilter.allCases) { item in
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                filter = item
                            }
                        } label: {
                            LAMChoiceChip(
                                title: chipTitle(for: item),
                                isSelected: filter == item
                            )
                        }
                        .buttonStyle(LAMPressableStyle(scale: 0.97))
                    }
                }
            }
        }
    }

    private func chipTitle(for item: FamilyFilter) -> String {
        let count = count(for: item)
        return "\(item.title) · \(count)"
    }

    private var emptyState: some View {
        CardSurface {
            VStack(spacing: 12) {
                EmptyStateCard(
                    icon: "magnifyingglass",
                    title: String(localized: "Модели не найдены"),
                    message: String(localized: "Попробуйте изменить поисковый запрос или сбросить фильтр."),
                    size: .compact
                )

                Button(String(localized: "Сбросить фильтры")) {
                    searchQuery = ""
                    filter = .all
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                .padding(.bottom, 18)
            }
        }
    }

    // MARK: - Filtering

    private var filteredFamilies: [ModelFamily] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        return ModelCatalog.families.filter { family in
            matchesFilter(family, filter: filter) && matchesQuery(family, query: query)
        }
    }

    private func count(for item: FamilyFilter) -> Int {
        ModelCatalog.families.count { matchesFilter($0, filter: item) }
    }

    private func matchesFilter(_ family: ModelFamily, filter: FamilyFilter) -> Bool {
        switch filter {
        case .all:
            true
        case .downloaded:
            family.variants.contains { library.isDownloaded($0) }
        case .text:
            !family.supportsImages
        case .vision:
            family.supportsImages
        }
    }

    private func matchesQuery(_ family: ModelFamily, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return family.title.localizedCaseInsensitiveContains(query)
            || family.author.localizedCaseInsensitiveContains(query)
            || family.tagline.localizedCaseInsensitiveContains(query)
            || family.capability.localizedCaseInsensitiveContains(query)
    }

    // MARK: - Storage

    private var storageLabel: String {
        String(
            localized: "Скачано \(downloadedCount) из \(ModelCatalog.variants.count)"
        )
            + " · \(librarySizeLabel)"
    }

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
        return "≈ \(ByteSizeFormatter.label(downloadedBytes))"
    }

    private var modelsFooter: String {
        if library.activeDownloadID != nil {
            return
                String(localized: "Скачивание можно прервать кнопкой «Отменить»; уже полученные файлы останутся в кэше, и следующий запуск продолжит с них.")
        }

        return
            String(localized: "Скачанные модели работают офлайн. Удаление активной модели выгрузит её из памяти — диалог сохранится. Для телефона обычно подходит 4-bit.")
    }
}
