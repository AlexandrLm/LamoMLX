import Foundation
import SwiftUI

/// Model library index: compact storage bar, search and capability filters,
/// and a scalable grid of model families.
struct SettingsModelsView: View {
    let model: ChatModel
    let library: ModelLibrary

    @Environment(\.dynamicTypeSize) private var typeSize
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
        .librarySearch(text: $searchQuery)
    }

    // MARK: - Top bar

    private var statusBar: some View {
        let phase = ModelPhaseStyle(
            phase: model.phase,
            isGenerating: model.isGenerating
        )

        // The largest text sizes need a line for each part.
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 8))

        return layout {
            HStack(spacing: 8) {
                Text(storageLabel)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.8)

                SettingsInfoButton(
                    help: SettingsHelp(
                        title: String(localized: "Библиотека моделей"),
                        text: modelsFooter
                    ),
                    side: 16
                )
            }

            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }

            NavigationLink {
                SettingsStorageView(model: model, library: library)
            } label: {
                Label(String(localized: "Хранилище"), systemImage: "internaldrive")
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(LAMColor.link)
            }
            .buttonStyle(.plain)

            ModelPhasePill(style: phase)
                .layoutPriority(1)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Search & Filters

    /// The search field itself is the system one (see `librarySearch`), so
    /// only the capability filters live in the content.
    private var searchAndFilters: some View {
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
                    .accessibilityAddTraits(filter == item ? .isSelected : [])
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
        let tokens = Self.searchTokens(searchQuery)
        return ModelCatalog.families.filter { family in
            matchesFilter(family, filter: filter) && Self.matches(family, tokens: tokens)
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

    /// Folded text of everything a tile shows plus the variants' precisions,
    /// so "8-bit" finds the families that ship one. Built once: the catalog
    /// is static, and typing then only scans prepared strings.
    private static let searchIndex: [ModelFamily.ID: String] = {
        var index: [ModelFamily.ID: String] = [:]
        for family in ModelCatalog.families {
            let fields =
                [
                    family.title, family.author, family.tagline, family.capability,
                    family.parameters, family.context,
                ] + family.variants.flatMap { [$0.shortTitle, "\($0.bits)bit"] }
            index[family.id] = SettingsModelsView.fold(fields.joined(separator: " "))
        }
        return index
    }()

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func searchTokens(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Every word must match somewhere: "qwen 2b" narrows instead of widening.
    private static func matches(_ family: ModelFamily, tokens: [String]) -> Bool {
        guard !tokens.isEmpty else { return true }
        guard let haystack = searchIndex[family.id] else { return false }
        return tokens.allSatisfy { haystack.contains($0) }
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
        library.downloadedVariants.reduce(0) { $0 + library.diskBytes(for: $1) }
    }

    private var librarySizeLabel: String {
        guard downloadedBytes > 0 else { return String(localized: "пусто") }
        return "≈ \(ByteSizeFormatter.label(downloadedBytes))"
    }

    private var modelsFooter: String {
        if library.activeDownloadID != nil {
            return
                String(localized: "Модели скачиваются по очереди. Скачивание можно прервать; уже полученные файлы останутся в кэше, и следующий запуск продолжит с них.")
        }

        return
            String(localized: "Скачанные модели работают офлайн. Удаление активной модели выгрузит её из памяти — диалог сохранится. Для телефона обычно подходит 4-bit.")
    }
}

private extension View {
    /// System search field: Cancel, keyboard handling and ⌘F for free.
    func librarySearch(text: Binding<String>) -> some View {
        #if os(iOS)
            searchable(
                text: text,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(String(localized: "Поиск модели или автора…"))
            )
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        #else
            searchable(text: text, prompt: Text(String(localized: "Поиск модели или автора…")))
                .autocorrectionDisabled()
        #endif
    }
}

#if DEBUG
    #Preview("Модели") {
        NavigationStack {
            SettingsModelsView(
                model: .preview(),
                library: .preview(
                    downloaded: Set(
                        ModelCatalog.families.prefix(3).flatMap { $0.variants.prefix(2) }.map(\.id)
                    )
                )
            )
        }
    }
#endif
