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
            case .active: String(localized: "Активные")
            case .pinned: String(localized: "Закреплённые")
            case .review: String(localized: "Проверить")
            case .all: String(localized: "Все")
            }
        }
    }

    @State private var query = ""
    @State private var filter: Filter = .active
    @State private var kind: MemoryKind?
    @State private var items: [MemoryItem] = []
    @State private var isLoading = false
    @State private var hasMore = false
    @State private var reloadToken = UUID()
    @FocusState private var isSearchFocused: Bool
    private let pageSize = 100

    var body: some View {
        SettingsScreen(title: String(localized: "Воспоминания")) {
            VStack(spacing: 10) {
                searchCard
                listCard
            }
        }
        .onAppear { Task { await reload(reset: true) } }
        .onChange(of: query) { _, _ in
            Task { await reload(reset: true) }
        }
        .onChange(of: filter) { _, _ in
            Task { await reload(reset: true) }
        }
        .onChange(of: kind) { _, _ in
            Task { await reload(reset: true) }
        }
    }

    // MARK: - Search

    private var searchCard: some View {
        SettingsCard(
            title: String(localized: "Поиск"),
            icon: "magnifyingglass",
            subtitle: items.isEmpty
                ? nil
                : String(localized: "Показано: \(items.count)")
        ) {
            searchField

            HStack(spacing: 6) {
                kindChip(String(localized: "Все типы"), value: nil)
                kindChip(String(localized: "Факты"), value: .semantic)
                kindChip(String(localized: "События"), value: .episodic)
                Spacer(minLength: 0)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Filter.allCases) { value in
                        filterChip(value)
                    }
                }
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(LAMColor.textTertiary)
                    .padding(.top, 1)

                Text(
                    String(
                        localized: "Поиск по ключевым словам. Смысловой поиск доступен инструменту в чате."
                    )
                )
                .font(LAMFont.micro(9))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LAMColor.textTertiary)

            TextField(String(localized: "Фраза из воспоминания"), text: $query)
                .textFieldStyle(.plain)
                .font(LAMFont.body(14))
                .foregroundStyle(LAMColor.textPrimary)
                .autocorrectionDisabled()
                .focused($isSearchFocused)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(LAMColor.textTertiary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Очистить поиск"))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .lamSurface(
            RoundedRectangle(cornerRadius: 10, style: .continuous),
            fill: LAMColor.surfaceMuted,
            border: isSearchFocused ? LAMColor.borderStrong : LAMColor.border,
            borderWidth: isSearchFocused ? 1 : 0.75
        )
    }

    private func kindChip(_ title: String, value: MemoryKind?) -> some View {
        let isSelected = kind == value

        return Button {
            kind = value
        } label: {
            LAMChoiceChip(title: title, isSelected: isSelected)
        }
        .buttonStyle(LAMPressableStyle(scale: 0.97))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func filterChip(_ value: Filter) -> some View {
        let isSelected = filter == value

        return Button {
            filter = value
        } label: {
            LAMChoiceChip(title: value.title, isSelected: isSelected)
        }
        .buttonStyle(LAMPressableStyle(scale: 0.97))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - List

    @ViewBuilder
    private var listCard: some View {
        if isLoading, items.isEmpty {
            CardSurface {
                HStack(spacing: 10) {
                    LAMActivityDots()
                    Text(String(localized: "Читаю память…"))
                        .font(LAMFont.mono(11))
                        .foregroundStyle(LAMColor.textSecondary)
                }
                .padding(18)
            }
        } else if items.isEmpty {
            CardSurface {
                MemoryEmptyState(title: emptyTitle, message: emptyMessage)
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
                        .buttonStyle(
                            LAMPressableStyle(highlight: LAMColor.surfaceMuted.opacity(0.6))
                        )
                        .contextMenu {
                            Button {
                                Task {
                                    await model.memory.setPinned(
                                        !item.userPinned, id: item.id)
                                    await reload(reset: true)
                                }
                            } label: {
                                Label(
                                    item.userPinned
                                        ? String(localized: "Открепить")
                                        : String(localized: "Закрепить"),
                                    systemImage: item.userPinned ? "pin.slash" : "pin")
                            }

                            Button(role: .destructive) {
                                Task {
                                    await model.memory.delete(id: item.id)
                                    await reload(reset: true)
                                }
                            } label: {
                                Label(
                                    String(localized: "Удалить"),
                                    systemImage: "trash")
                            }
                        }

                        if item.id != items.last?.id {
                            LAMDivider()
                                .padding(.leading, 60)
                        }
                    }

                    if hasMore {
                        LAMDivider()
                            .padding(.leading, 60)

                        Button {
                            Task { await reload(reset: false) }
                        } label: {
                            HStack(spacing: 7) {
                                if isLoading {
                                    LAMActivityDots(active: true)
                                } else {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                }

                                Text(String(localized: "Показать ещё"))
                            }
                            .font(LAMFont.label(13))
                            .foregroundStyle(LAMColor.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 13)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(
                            LAMPressableStyle(highlight: LAMColor.surfaceMuted.opacity(0.6))
                        )
                        .disabled(isLoading)
                    }
                }
            }
        }
    }

    // MARK: - Copy

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var emptyTitle: String {
        if !trimmedQuery.isEmpty { return String(localized: "Ничего не найдено") }
        if filter == .review { return String(localized: "Всё проверено") }
        return String(localized: "Пока пусто")
    }

    private var emptyMessage: String {
        if !trimmedQuery.isEmpty {
            return String(localized: "По этому запросу ничего не найдено.")
        }
        switch filter {
        case .pinned:
            return String(localized: "Закрепите важное в карточке воспоминания.")
        case .review:
            return String(localized: "Спорных воспоминаний нет.")
        case .active, .all:
            return String(localized: "Память заполняется автоматически после успешных ответов.")
        }
    }

    /// Loads one page. A token prevents a slower, older query from overwriting
    /// the results of the newest search or filter.
    private func reload(reset: Bool) async {
        let token = UUID()
        reloadToken = token
        isLoading = true
        let status: MemoryStatus? = filter == .all ? nil : .active
        let fetched = await model.memory.memories(
            search: query,
            kind: kind,
            status: status,
            needsReview: filter == .review ? true : nil,
            pinned: filter == .pinned ? true : nil,
            limit: pageSize + 1,
            offset: reset ? 0 : items.count)

        guard reloadToken == token else { return }
        let page = Array(fetched.prefix(pageSize))
        if reset {
            items = page
        } else {
            items.append(contentsOf: page)
        }
        hasMore = fetched.count > pageSize
        isLoading = false
    }
}
