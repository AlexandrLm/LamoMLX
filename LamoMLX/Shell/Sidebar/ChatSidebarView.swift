import SwiftUI

/// The sidebar: the mark with the state of the model, settings and a new chat,
/// then apps, notebooks and chats in one list. The open one is the only raised row.
struct ChatSidebarView: View {
    let model: ChatModel
    let notebooks: NotebookController
    let miniApps: MiniAppLibrary
    let onNewChat: () -> Void
    let onOpenConversation: (UUID) -> Void
    let onOpenNotebook: (UUID) -> Void
    let onNewNotebook: () -> Void
    let onOpenApp: (MiniApp.ID) -> Void
    let onEditApp: (MiniApp.ID) -> Void
    let onNewApp: () -> Void
    let onOpenSettings: () -> Void
    let onClose: () -> Void

    @State private var query = ""
    /// The query the list is built from: search also reads message text, so it is
    /// not worth running on every keystroke.
    @State private var activeQuery = ""
    @State private var pendingDeletion: StoredConversation?
    @State private var pendingNotebookDeletion: Notebook?
    @State private var pendingRename: StoredConversation?
    @State private var pendingNotebookRename: Notebook?
    @State private var showsNotebooks = true
    @FocusState private var isSearchFocused: Bool
    /// The floating search is expanded into a field; collapsed, it is a button.
    @State private var isSearching = false

    var body: some View {
        // Compute the filtered groups once per body instead of in both the
        // empty-state check and the ForEach.
        let groups = groups
        VStack(spacing: 0) {
            SidebarHeader(model: model, onClose: onClose)
            SidebarActions(
                model: model, onOpenSettings: onOpenSettings, onNewChat: onNewChat)
            chatList(groups)
        }
        #if os(iOS)
            .background {
                backdrop
                    .clipShape(
                        UnevenRoundedRectangle(
                            bottomTrailingRadius: 30,
                            topTrailingRadius: 30,
                            style: .continuous
                        )
                    )
                    .ignoresSafeArea()
            }
        #else
            .background { backdrop.ignoresSafeArea() }
        #endif
        .task(id: query) {
            if query.isEmpty {
                activeQuery = ""
                return
            }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            activeQuery = query
        }
        .modifier(
            SidebarDialogs(
                renaming: $pendingRename, deleting: $pendingDeletion,
                texts: .init(
                    rename: String(localized: "Переименовать чат"),
                    delete: String(localized: "Удалить чат?"),
                    deleteMessage: {
                        String(localized: "«\($0)» будет удалён с этого устройства.")
                    }),
                title: \.title,
                onRename: { model.renameConversation($0, to: $1) },
                onDelete: { id in Task { await model.deleteConversation(id) } }))
        .modifier(
            SidebarDialogs(
                renaming: $pendingNotebookRename, deleting: $pendingNotebookDeletion,
                texts: .init(
                    rename: String(localized: "Переименовать блокнот"),
                    delete: String(localized: "Удалить блокнот?"),
                    deleteMessage: {
                        String(
                            localized:
                                "«\($0)», его источники, чат и заметки будут удалены с этого устройства."
                        )
                    }),
                title: \.title,
                onRename: { notebooks.rename($0, to: $1) },
                onDelete: { notebooks.deleteNotebook($0) }))
    }

    /// A plain panel background without a gradient.
    private var backdrop: some View {
        LAMColor.sidebar
    }

    // MARK: - List

    private func chatList(_ groups: [ConversationGroup]) -> some View {
        List {
            appSection
            notebookSection

            if groups.isEmpty {
                SidebarEmptyState(activeQuery: activeQuery)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(groups) { group in
                    Section {
                        // The group title is an ordinary row, not a sticky header: this way it needs
                        // no solid background.
                        groupTitleRow(group.title)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(
                                EdgeInsets(top: 18, leading: 18, bottom: 6, trailing: 8)
                            )

                        ForEach(group.conversations) { conversation in
                            row(conversation)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(
                                    EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
                                )
                        }
                    }
                    .listSectionSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        // The rows bring their own height; the list would stretch the titles.
        .environment(\.defaultMinListRowHeight, 0)
        #if os(iOS)
            .listSectionSpacing(0)
        #endif
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        // Scrolling stays inside the list: otherwise rows slid under the home
        // indicator and into the rounded corner of the panel.
        .clipped()
        .lamAnimation(LAMMotion.move, value: model.conversations.count)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarSearchBar(
                query: $query,
                isSearching: $isSearching,
                isSearchFocused: $isSearchFocused
            )
        }
    }

    // MARK: - Mini apps

    @ViewBuilder
    private var appSection: some View {
        if activeQuery.isEmpty || !SidebarApps.matches(activeQuery, in: miniApps).isEmpty {
            SidebarApps(
                library: miniApps, query: activeQuery, onOpen: onOpenApp, onEdit: onEditApp,
                onNew: onNewApp
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 8, leading: 18, bottom: 10, trailing: 12))
        }
    }

    // MARK: - Notebooks

    @ViewBuilder
    private var notebookSection: some View {
        let matches = notebookMatches
        if activeQuery.isEmpty || !matches.isEmpty {
            Section {
                notebookHeaderRow
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 18, bottom: 4, trailing: 12))

                if showsNotebooks || !activeQuery.isEmpty {
                    ForEach(matches) { notebook in
                        notebookRow(notebook)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                    }
                }
            }
            .listSectionSeparator(.hidden)
        }
    }

    private var notebookMatches: [Notebook] {
        let needle = activeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return notebooks.notebooks }
        return notebooks.notebooks.filter { $0.title.localizedCaseInsensitiveContains(needle) }
    }

    private var notebookHeaderRow: some View {
        HStack(spacing: 8) {
            Button {
                withLAMAnimation(LAMMotion.move) { showsNotebooks.toggle() }
            } label: {
                HStack(spacing: 6) {
                    CardSectionLabel(title: String(localized: "Блокноты"))
                    LAMDisclosureIndicator(isExpanded: showsNotebooks)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(
                showsNotebooks ? String(localized: "развёрнуто") : String(localized: "свёрнуто"))

            Spacer(minLength: 0)

            Button(action: onNewNotebook) {
                Image(systemName: "plus")
                    .font(LAMFont.icon(.regular, .semibold))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Новый блокнот"))
        }
    }

    private func notebookRow(_ notebook: Notebook) -> some View {
        let isCurrent = notebooks.currentID == notebook.id
        return ConversationRow(title: notebook.title, isCurrent: isCurrent, icon: "books.vertical") {
            onOpenNotebook(notebook.id)
        }
        .disabled(model.isBusy)
        .contextMenu {
            Button {
                pendingNotebookRename = notebook
            } label: {
                Label("Переименовать", systemImage: "pencil")
            }

            Divider()

            Button(role: .destructive) {
                pendingNotebookDeletion = notebook
            } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
        #if os(iOS)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    pendingNotebookDeletion = notebook
                } label: {
                    Label("Удалить", systemImage: "trash")
                }
            }
        #endif
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func groupTitleRow(_ title: String) -> some View {
        CardSectionLabel(title: title)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ conversation: StoredConversation) -> some View {
        let isCurrent =
            conversation.id == model.currentConversationID && notebooks.currentID == nil

        return ConversationRow(
            title: conversation.title,
            isCurrent: isCurrent
        ) {
            onOpenConversation(conversation.id)
        }
        .disabled(model.isBusy)
        .contextMenu {
            pinButton(conversation)

            Button {
                pendingRename = conversation
            } label: {
                Label(String(localized: "Переименовать"), systemImage: "pencil")
            }

            ShareLink(
                item: ChatExportDocument(conversation: conversation),
                preview: SharePreview(conversation.title)
            ) {
                Label(String(localized: "Экспорт в Markdown"), systemImage: "square.and.arrow.up")
            }

            Divider()

            Button(role: .destructive) {
                pendingDeletion = conversation
            } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
        #if os(iOS)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    pendingDeletion = conversation
                } label: {
                    Label("Удалить", systemImage: "trash")
                }
            }
            .swipeActions(edge: .leading) {
                pinButton(conversation)
                    .tint(LAMColor.signal)
            }
        #endif
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func pinButton(_ conversation: StoredConversation) -> some View {
        let isPinned = conversation.isPinned == true
        return Button {
            model.setPinned(conversation.id, !isPinned)
        } label: {
            if isPinned {
                Label("Открепить", systemImage: "pin.slash")
            } else {
                Label("Закрепить", systemImage: "pin")
            }
        }
    }

    // MARK: - Data

    private var groups: [ConversationGroup] {
        let needle = activeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        // `conversations` is kept newest-first by load/persist/delete; sorting
        // it again on every body was redundant. Search uses the cached index.
        let matches: [StoredConversation]
        if needle.isEmpty {
            matches = model.conversations
        } else {
            let ids = model.conversationIDs(matching: needle)
            matches = model.conversations.filter { ids.contains($0.id) }
        }

        var order: [String] = []
        var buckets: [String: [StoredConversation]] = [:]

        let pinned = matches.filter { $0.isPinned == true }
        if !pinned.isEmpty {
            let title = String(localized: "Закреплённые")
            order.append(title)
            buckets[title] = pinned
        }
        for conversation in matches where conversation.isPinned != true {
            let title = groupTitle(for: conversation.updatedAt)
            if buckets[title] == nil {
                order.append(title)
            }
            buckets[title, default: []].append(conversation)
        }

        return order.map { ConversationGroup(title: $0, conversations: buckets[$0] ?? []) }
    }

    private func groupTitle(for date: Date) -> String {
        let calendar = Calendar.current
        let days =
            calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: date),
                to: calendar.startOfDay(for: Date())
            ).day ?? 0

        switch days {
        case 0:
            return String(localized: "Сегодня")
        case 1:
            return String(localized: "Вчера")
        case 2...7:
            return String(localized: "Предыдущие 7 дней")
        case 8...30:
            return String(localized: "Предыдущие 30 дней")
        default:
            let text = LAMFormat.monthYear(date)
            return text.prefix(1).uppercased() + text.dropFirst()
        }
    }
}
