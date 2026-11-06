import SwiftUI

/// Боковая панель: точечная идентичность, мягкое сияние цвета `signal` позади
/// логотипа и несколько стеклянных элементов (Liquid Glass на iOS/macOS 26,
/// материал на старых системах). Акцент остаётся один — открытый чат.
struct ChatSidebarView: View {
    let model: ChatModel
    let onNewChat: () -> Void
    let onOpenConversation: (UUID) -> Void
    let onOpenSettings: () -> Void
    let onClose: () -> Void

    @State private var query = ""
    /// Запрос, по которому реально строится список: поиск идёт и по тексту
    /// сообщений, поэтому на каждый символ его запускать незачем.
    @State private var activeQuery = ""
    @State private var pendingDeletion: StoredConversation?
    @State private var showsDeleteConfirmation = false
    @FocusState private var isSearchFocused: Bool
    /// Плавающий поиск раскрыт в строку ввода; свёрнутый — круглая кнопка.
    @State private var isSearching = false

    private var chipShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
    }

    var body: some View {
        // Compute the filtered groups once per body instead of in both the
        // empty-state check and the ForEach.
        let groups = groups
        VStack(spacing: 0) {
            header
            actions
            modeSelector
            chatList(groups)
        }
        #if os(iOS)
            .background {
                backdrop.clipShape(
                    UnevenRoundedRectangle(
                        bottomTrailingRadius: 30,
                        topTrailingRadius: 30,
                        style: .continuous
                    )
                )
            }
        #else
            .background { backdrop }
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
        .onChange(of: showsDeleteConfirmation) { _, isPresented in
            if !isPresented {
                pendingDeletion = nil
            }
        }
    }

    /// Ровный фон панели без градиента.
    private var backdrop: some View {
        LAMColor.sidebar.ignoresSafeArea()
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 9) {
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
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .floatingGlass(in: Circle(), interactive: true)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(String(localized: "Закрыть меню"))
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 16)
    }

    private var statusText: String {
        switch model.phase {
        case .idle:
            return String(localized: "ожидание")
        case .downloading(let progress):
            return String(
                localized:
                    "загрузка \(progress.formatted(.percent.precision(.fractionLength(0))))"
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

    /// Слева настройки, справа зелёная кнопка нового чата.
    private var actions: some View {
        GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                settingsButton
                newChatButton
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    /// Chat/code switch under the new-chat action. The mode is sticky per
    /// conversation, so it belongs with the conversation controls rather than
    /// inside the composer.
    @ViewBuilder
    private var modeSelector: some View {
        if model.agentRuntimeEnabled {
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "Режим агента"))
                    .font(LAMFont.micro(9))
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .padding(.horizontal, 4)

                HStack(spacing: 3) {
                    ForEach(AgentMode.allCases, id: \.self) { mode in
                        Button {
                            model.setAgentMode(mode)
                        } label: {
                            HStack(spacing: 5) {
                                Image(
                                    systemName: mode == .chat
                                        ? "bubble.left"
                                        : "chevron.left.forwardslash.chevron.right"
                                )
                                .font(.system(size: 10, weight: .semibold))

                                Text(
                                    mode == .chat
                                        ? String(localized: "Чат")
                                        : String(localized: "Агент")
                                )
                                .font(LAMFont.label(12))
                            }
                            .foregroundStyle(
                                mode == model.agentMode
                                    ? LAMColor.onSignal
                                    : LAMColor.textSecondary
                            )
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .background(
                                Capsule().fill(
                                    mode == model.agentMode
                                        ? LAMColor.signal : Color.clear
                                )
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canChangeAgentMode)
                        .accessibilityAddTraits(
                            mode == model.agentMode ? .isSelected : []
                        )
                    }
                }
                .padding(3)
                .background(Capsule().fill(LAMColor.surfaceMuted.opacity(0.75)))
                .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                .opacity(canChangeAgentMode ? 1 : 0.55)
                .disabled(!canChangeAgentMode)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .animation(.snappy(duration: 0.2), value: model.agentMode)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "Режим агента"))
        }
    }

    private var canChangeAgentMode: Bool {
        !model.isGenerating && !model.isBusy
    }

    private var settingsButton: some View {
        Button(action: onOpenSettings) {
            Image(systemName: "gearshape")
                .font(.system(size: 16, weight: .regular))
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
                    .font(.system(size: 14, weight: .semibold))

                Text("Новый чат")
                    .font(LAMFont.label(14))
            }
            .foregroundStyle(LAMColor.onSignal)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .floatingGlass(in: Capsule(), tint: LAMColor.signal, interactive: true)
        .disabled(model.isBusy)
        .opacity(model.isBusy ? 0.4 : 1)
        .animation(.easeOut(duration: 0.2), value: model.isBusy)
        .accessibilityLabel(String(localized: "Новый чат"))
    }

    // MARK: - Floating search

    /// Круглая стеклянная кнопка внизу справа. По нажатию растягивается в
    /// строку поиска; пустой запрос и потеря фокуса сворачивают её обратно.
    /// Лежит в нижнем `safeAreaInset`, поэтому поднимается над клавиатурой, а
    /// последние чаты можно прокрутить выше неё.
    private var floatingSearch: some View {
        GlassGroup(spacing: 8) {
            Group {
                if isSearching {
                    searchField
                        .transition(.opacity)
                } else {
                    Button {
                        withAnimation(.snappy(duration: 0.28)) { isSearching = true }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(LAMColor.textPrimary)
                            .frame(width: 50, height: 50)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                    .accessibilityLabel(String(localized: "Поиск по чатам"))
                }
            }
            .frame(height: 50)
            .frame(maxWidth: isSearching ? .infinity : 50)
            .floatingGlass(in: Capsule(), interactive: !isSearching)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .animation(.snappy(duration: 0.28), value: isSearching)
        .onChange(of: isSearching) { _, searching in
            if searching { isSearchFocused = true }
        }
        .onChange(of: isSearchFocused) { _, focused in
            // Фокус ушёл, а запроса нет: сворачиваем обратно в кнопку.
            if !focused, query.isEmpty, isSearching {
                withAnimation(.snappy(duration: 0.28)) { isSearching = false }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSearchFocused ? LAMColor.accent : LAMColor.textTertiary)

            TextField(
                "Поиск по чатам",
                text: $query,
                prompt: Text("Поиск по чатам").foregroundStyle(LAMColor.textTertiary)
            )
            .textFieldStyle(.plain)
            .font(LAMFont.body(15))
            .foregroundStyle(LAMColor.textPrimary)
            .tint(LAMColor.accent)
            .focused($isSearchFocused)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .onSubmit { isSearchFocused = false }

            Button {
                query = ""
                isSearchFocused = false
                withAnimation(.snappy(duration: 0.28)) { isSearching = false }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Закрыть поиск"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
    }

    // MARK: - List

    private func chatList(_ groups: [ConversationGroup]) -> some View {
        List {
            if groups.isEmpty {
                emptyState
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(groups) { group in
                    Section {
                        // Заголовок группы — обычная строка, а не прилипающий
                        // header: так под ним не нужен сплошной фон.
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
        .softScrollEdges(.bottom)
        // Прокрутка не выходит за рамки списка: без этого строки уезжали под
        // home-индикатор и в скруглённый угол панели.
        .clipped()
        .animation(.snappy(duration: 0.25), value: model.conversations.count)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            floatingSearch
        }
    }

    private func groupTitleRow(_ title: String) -> some View {
        Text(title)
            .font(LAMFont.micro(9))
            .tracking(1.2)
            .textCase(.uppercase)
            .foregroundStyle(LAMColor.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: activeQuery.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(LAMColor.textTertiary)
                .frame(width: 48, height: 48)
                .background(Circle().fill(LAMColor.surfaceMuted.opacity(0.6)))
                .overlay(Circle().strokeBorder(LAMColor.border.opacity(0.7), lineWidth: 0.5))

            VStack(spacing: 5) {
                Text(
                    activeQuery.isEmpty
                        ? String(localized: "Пока нет чатов")
                        : String(localized: "Ничего не найдено")
                )
                    .font(LAMFont.label(13))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(
                    activeQuery.isEmpty
                        ? String(localized: "Отправьте первое сообщение — чат появится здесь.")
                        : String(localized: "Попробуйте другой запрос.")
                )
                .font(LAMFont.mono(10.5))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }

    private func row(_ conversation: StoredConversation) -> some View {
        let isCurrent = conversation.id == model.currentConversationID

        return ConversationRow(
            title: conversation.title,
            isCurrent: isCurrent
        ) {
            onOpenConversation(conversation.id)
        }
        .disabled(model.isBusy)
        .contextMenu {
            Button(role: .destructive) {
                askToDelete(conversation)
            } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    // MARK: - Data

    private var groups: [ConversationGroup] {
        let needle = activeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = model.conversations
            .sorted { $0.updatedAt > $1.updatedAt }
            .filter { conversation in
                guard !needle.isEmpty else { return true }
                return conversation.title.localizedCaseInsensitiveContains(needle)
                    || conversation.messages.contains { message in
                        message.text.localizedCaseInsensitiveContains(needle)
                    }
            }

        var order: [String] = []
        var buckets: [String: [StoredConversation]] = [:]

        for conversation in matches {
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
            let text = date.formatted(.dateTime.month(.wide).year())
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
