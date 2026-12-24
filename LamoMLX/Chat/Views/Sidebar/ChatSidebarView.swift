import SwiftUI

/// The sidebar: the dotted identity, a soft `signal` glow behind the logo and
/// a few glass elements (Liquid Glass on iOS/macOS 26, a material on older
/// systems). There is a single accent, the open chat.
struct ChatSidebarView: View {
    let model: ChatModel
    let notebooks: NotebookController
    let onNewChat: () -> Void
    let onOpenConversation: (UUID) -> Void
    let onOpenNotebook: (UUID) -> Void
    let onNewNotebook: () -> Void
    let onOpenSettings: () -> Void
    let onClose: () -> Void

    @State private var query = ""
    /// The query the list is built from: search also reads message text, so it is
    /// not worth running on every keystroke.
    @State private var activeQuery = ""
    @State private var pendingDeletion: StoredConversation?
    @State private var pendingNotebookDeletion: Notebook?
    @State private var showsNotebooks = true
    @State private var showsDeleteConfirmation = false
    @State private var pendingRename: StoredConversation?
    @State private var pendingNotebookRename: Notebook?
    @State private var renameText = ""
    @FocusState private var isSearchFocused: Bool
    /// The floating search is expanded into a field; collapsed, it is a button.
    @State private var isSearching = false

    var body: some View {
        // Compute the filtered groups once per body instead of in both the
        // empty-state check and the ForEach.
        let groups = groups
        VStack(spacing: 0) {
            header
            actions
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
        .confirmationDialog(
            "Удалить чат?",
            isPresented: $showsDeleteConfirmation,
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { conversation in
            Button("Удалить", role: .destructive) {
                Task {
                    await model.deleteConversation(conversation.id)
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { conversation in
            Text("«\(conversation.title)» будет удалён с этого устройства.")
        }
        .confirmationDialog(
            "Удалить блокнот?",
            isPresented: Binding(
                get: { pendingNotebookDeletion != nil },
                set: { if !$0 { pendingNotebookDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingNotebookDeletion
        ) { notebook in
            Button("Удалить", role: .destructive) {
                notebooks.deleteNotebook(notebook.id)
            }
            Button("Отмена", role: .cancel) {}
        } message: { notebook in
            Text("«\(notebook.title)», его источники, чат и заметки будут удалены с этого устройства.")
        }
        .alert(
            String(localized: "Переименовать блокнот"),
            isPresented: Binding(
                get: { pendingNotebookRename != nil },
                set: { if !$0 { pendingNotebookRename = nil } })
        ) {
            TextField(String(localized: "Название"), text: $renameText)
            Button(String(localized: "Сохранить")) {
                if let notebook = pendingNotebookRename {
                    notebooks.rename(notebook.id, to: renameText)
                }
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        }
        .alert(
            String(localized: "Переименовать чат"),
            isPresented: Binding(
                get: { pendingRename != nil },
                set: { if !$0 { pendingRename = nil } })
        ) {
            TextField(String(localized: "Название"), text: $renameText)
            Button(String(localized: "Сохранить")) {
                if let conversation = pendingRename {
                    model.renameConversation(conversation.id, to: renameText)
                }
                pendingRename = nil
            }
            Button(String(localized: "Отмена"), role: .cancel) { pendingRename = nil }
        }
        .onChange(of: showsDeleteConfirmation) { _, isPresented in
            if !isPresented {
                pendingDeletion = nil
            }
        }
    }

    /// A plain panel background without a gradient.
    private var backdrop: some View {
        LAMColor.sidebar
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 10) {
                LAMWordmark(
                    dotSize: 3.1,
                    spacing: 2.6,
                    isLive: model.isGenerating
                )

                LAMStatusCaption(text: statusText, isActive: isActive)
            }

            Spacer(minLength: 8)

            Button(action: onClose) {
                Image(systemName: closeIcon)
                    .font(LAMFont.icon(.regular, .semibold))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .floatingGlass(in: Circle(), interactive: true)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(String(localized: "Закрыть меню"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }

    private var statusText: String {
        switch model.phase {
        case .idle:
            return String(localized: "ожидание")
        case .downloading(let progress):
            return String(
                localized:
                    "загрузка \(LAMFormat.percent(progress))"
            )
        case .loading:
            return String(localized: "загрузка")
        case .failed:
            return String(localized: "ошибка")
        case .ready:
            return model.isGenerating
                ? String(localized: "думает") : String(localized: "готова")
        }
    }

    private var isActive: Bool {
        if case .ready = model.phase {
            return true
        }
        return false
    }

    // MARK: - Top controls

    /// Settings on the left, the green new-chat button on the right.
    private var actions: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                settingsButton
                newChatButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var settingsButton: some View {
        Button(action: onOpenSettings) {
            Image(systemName: "gearshape")
                .font(LAMFont.icon(.large, .regular))
                .foregroundStyle(LAMColor.textPrimary)
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Circle(), interactive: true)
        .accessibilityLabel(String(localized: "Настройки"))
    }

    private var newChatButton: some View {
        Button(action: onNewChat) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil")
                    .font(LAMFont.icon(.medium, .semibold))

                Text("Новый чат")
                    .font(LAMFont.rowTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundStyle(LAMColor.onSignal)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Capsule(), tint: LAMColor.signal, interactive: true)
        .disabled(model.isBusy)
        .opacity(model.isBusy ? 0.4 : 1)
        .lamAnimation(LAMMotion.fade, value: model.isBusy)
        .accessibilityLabel(String(localized: "Новый чат"))
    }

    // MARK: - List

    private func chatList(_ groups: [ConversationGroup]) -> some View {
        List {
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
                                EdgeInsets(top: 12, leading: 18, bottom: 4, trailing: 8)
                            )

                        ForEach(group.conversations) { conversation in
                            row(conversation)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(
                                    EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8)
                                )
                        }
                    }
                    .listSectionSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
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
                            .listRowInsets(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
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
                    Text("Блокноты")
                        .lamCaption()
                        .foregroundStyle(LAMColor.textTertiary)
                    LAMDisclosureIndicator(isExpanded: showsNotebooks)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(
                showsNotebooks ? String(localized: "развёрнуто") : String(localized: "свёрнуто"))

            Spacer(minLength: 0)

            Button(action: onNewNotebook) {
                Image(systemName: "plus")
                    .font(LAMFont.icon(.regular, .semibold))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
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
                renameText = notebook.title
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
        Text(title)
            .lamCaption()
            .foregroundStyle(LAMColor.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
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
                renameText = conversation.title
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
                askToDelete(conversation)
            } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
        #if os(iOS)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    askToDelete(conversation)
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

    private func askToDelete(_ conversation: StoredConversation) {
        pendingDeletion = conversation
        showsDeleteConfirmation = true
    }

    private var closeIcon: String {
        #if os(iOS)
            "xmark"
        #else
            "sidebar.left"
        #endif
    }
}
