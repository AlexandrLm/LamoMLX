import SwiftUI

@MainActor
struct MemoryListView: View {
    let model: ChatModel

    enum Filter: String, CaseIterable, Identifiable {
        case active
        case pinned
        case review
        case all

        var id: String { rawValue }

        var title: String {
            switch self {
            case .active: "Активные"
            case .pinned: "Закреплённые"
            case .review: "Проверить"
            case .all: "Все"
            }
        }
    }

    @State private var query = ""
    @State private var filter: Filter = .active
    @State private var kind: MemoryKind?
    @State private var items: [MemoryItem] = []
    @State private var isLoading = false

    var body: some View {
        SettingsScreen(title: "Воспоминания") {
            VStack(spacing: 12) {
                searchCard
                listCard
            }
        }
        .task { await reload() }
        .onChange(of: query) { _, _ in
            Task { await reload() }
        }
        .onChange(of: filter) { _, _ in
            Task { await reload() }
        }
        .onChange(of: kind) { _, _ in
            Task { await reload() }
        }
    }

    private var searchCard: some View {
        SettingsCard(
            title: "Поиск",
            icon: "magnifyingglass",
            subtitle: "\(items.count.formatted()) найдено"
        ) {
            TextField("Фраза из воспоминания", text: $query)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()

            Picker("Тип", selection: $kind) {
                Text("Все типы").tag(MemoryKind?.none)
                Text("Факты").tag(MemoryKind?.some(.semantic))
                Text("События").tag(MemoryKind?.some(.episodic))
            }
            .pickerStyle(.segmented)

            Picker("Фильтр", selection: $filter) {
                ForEach(Filter.allCases) { value in
                    Text(value.title).tag(value)
                }
            }
            .pickerStyle(.menu)
        }
    }

    @ViewBuilder
    private var listCard: some View {
        if isLoading, items.isEmpty {
            CardSurface {
                HStack(spacing: 10) {
                    LAMActivityDots()
                    Text("Читаю память…")
                        .font(LAMFont.mono(11))
                        .foregroundStyle(LAMColor.textSecondary)
                }
                .padding(18)
            }
        } else if items.isEmpty {
            CardSurface {
                MemoryEmptyState(
                    title: "Пока пусто",
                    message: query.isEmpty
                        ? "Включите автоматическое извлечение или скажите «Запомни, что…»."
                        : "По этому запросу ничего не найдено."
                )
            }
        } else {
            CardSurface {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        NavigationLink {
                            MemoryDetailView(model: model, item: item)
                        } label: {
                            MemoryItemRow(item: item)
                        }
                        .buttonStyle(.plain)

                        if item.id != items.last?.id {
                            LAMDivider()
                                .padding(.leading, 60)
                        }
                    }
                }
            }
        }
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        let status: MemoryStatus? = filter == .all ? nil : .active
        items = await model.memory.memories(
            search: query,
            kind: kind,
            status: status,
            needsReview: filter == .review ? true : nil,
            pinned: filter == .pinned ? true : nil)
    }
}
