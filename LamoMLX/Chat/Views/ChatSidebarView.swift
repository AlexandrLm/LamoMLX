import SwiftUI

/// Боковая панель: точечная идентичность, мягкое сияние цвета `signal` позади
/// логотипа и несколько стеклянных элементов (Liquid Glass на iOS/macOS 26,
/// материал на старых системах). Акцент остаётся один — открытый чат.
struct ChatSidebarView: View {
    let model: ChatModel
    let onNewChat: () -> Void
    let onOpenConversation: (UUID) -> Void
    let onOpenSettings: () -> Void
    let onOpenMetrics: () -> Void
    let onClose: () -> Void

    @State private var query = ""
    /// Запрос, по которому реально строится список: поиск идёт и по тексту
    /// сообщений, поэтому на каждый символ его запускать незачем.
    @State private var activeQuery = ""
    @State private var pendingDeletion: StoredConversation?
    @State private var showsDeleteConfirmation = false
    @FocusState private var isSearchFocused: Bool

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
            chatList(groups)
            footer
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
            .sidebarGlass(in: Circle(), interactive: true)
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

    // MARK: - Search + new chat

    private var actions: some View {
        SidebarGlassGroup(spacing: 8) {
            VStack(spacing: 8) {
                newChatButton
                searchField
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private var newChatButton: some View {
        Button(action: onNewChat) {
            HStack(spacing: 9) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)

                Text("Новый чат")
                    .font(LAMFont.body(14))

                Spacer(minLength: 8)

                #if os(macOS)
                    Text("⌘N")
                        .font(LAMFont.micro(9))
                        .foregroundStyle(LAMColor.textTertiary)
                #endif
            }
            .foregroundStyle(LAMColor.textPrimary)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .contentShape(chipShape)
        }
        .buttonStyle(.plain)
        .sidebarGlass(in: chipShape, tint: LAMColor.accent.opacity(0.28), interactive: true)
        .disabled(model.isBusy)
        .opacity(model.isBusy ? 0.4 : 1)
        .animation(.easeOut(duration: 0.2), value: model.isBusy)
        .accessibilityLabel(String(localized: "Новый чат"))
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isSearchFocused ? LAMColor.accent : LAMColor.textTertiary)

            TextField(
                "",
                text: $query,
                prompt: Text("Поиск по чатам").foregroundStyle(LAMColor.textTertiary)
            )
            .textFieldStyle(.plain)
            .font(LAMFont.body(13.5))
            .foregroundStyle(LAMColor.textPrimary)
            .tint(LAMColor.accent)
            .focused($isSearchFocused)
            .autocorrectionDisabled()
            .submitLabel(.search)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(LAMColor.textTertiary)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .accessibilityLabel(String(localized: "Очистить поиск"))
            }
        }
        .padding(.horizontal, 13)
        .frame(height: 40)
        .sidebarGlass(in: chipShape)
        .overlay(
            chipShape.strokeBorder(
                LAMColor.accent.opacity(isSearchFocused ? 0.55 : 0),
                lineWidth: 1
            )
        )
        .animation(.easeOut(duration: 0.2), value: isSearchFocused)
        .animation(.snappy(duration: 0.2), value: query.isEmpty)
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
        .animation(.snappy(duration: 0.25), value: model.conversations.count)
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
        #if os(iOS)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    askToDelete(conversation)
                } label: {
                    Label("Удалить", systemImage: "trash")
                }
            }
        #endif
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    // MARK: - Footer

    private var footer: some View {
        SidebarGlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                footerTile(
                    String(localized: "Настройки"),
                    systemImage: "gearshape",
                    action: onOpenSettings
                )
                footerTile(
                    String(localized: "Показатели"),
                    systemImage: "gauge.with.dots.needle.67percent",
                    action: onOpenMetrics
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private func footerTile(
        _ title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(LAMColor.textSecondary)

                Text(title)
                    .font(LAMFont.body(12.5))
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .contentShape(chipShape)
        }
        .buttonStyle(.plain)
        .sidebarGlass(in: chipShape, interactive: true)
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

// MARK: - Liquid Glass helpers

@available(iOS 26.0, macOS 26.0, *)
private func makeSidebarGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}

private extension View {
    /// Liquid Glass на iOS 26 / macOS 26, материал со своей кромкой на старых.
    @ViewBuilder
    func sidebarGlass<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(makeSidebarGlass(tint: tint, interactive: interactive), in: shape)
        } else {
            background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(tint ?? LAMColor.surface.opacity(0.7))
                    shape.stroke(LAMColor.border, lineWidth: 0.75)
                }
            }
        }
    }
}

/// `GlassEffectContainer` на новых системах: соседние стеклянные элементы
/// рендерятся вместе и не накладываются друг на друга.
private struct SidebarGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}