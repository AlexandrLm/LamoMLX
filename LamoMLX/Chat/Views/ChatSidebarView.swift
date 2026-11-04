import SwiftUI

/// Chat sidebar in the spirit of ChatGPT / Claude: flat list, soft rounded
/// rows, compact search with a "new chat" button, and a quiet footer.
struct ChatSidebarView: View {
    let model: ChatModel
    let onNewChat: () -> Void
    let onOpenConversation: (UUID) -> Void
    let onOpenSettings: () -> Void
    let onOpenMetrics: () -> Void
    let onClose: () -> Void

    @State private var query = ""
    @State private var pendingDeletion: StoredConversation?
    @State private var showsDeleteConfirmation = false

    var body: some View {
        // Compute the filtered groups once per body instead of in both the
        // empty-state check and the ForEach.
        let groups = groups
        VStack(spacing: 0) {
            header
            searchRow
            chatList(groups)
            footer
        }
        .background(Color.sidebarBackground.ignoresSafeArea())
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

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Text("Чаты")
                .font(.title2.weight(.bold))

            Spacer(minLength: 8)

            Button(action: onClose) {
                Image(systemName: closeIcon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Закрыть меню")
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    // MARK: - Search + new chat

    private var searchRow: some View {
        HStack(spacing: 8) {
            searchField

            Button(action: onNewChat) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy)
            .opacity(model.isBusy ? 0.4 : 1)
            .accessibilityLabel("Новый чат")
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Поиск", text: $query)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Очистить поиск")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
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
                        ForEach(group.conversations) { conversation in
                            row(conversation)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(
                                    EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8)
                                )
                        }
                    } header: {
                        Text(group.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(nil)
                            .padding(.leading, 8)
                    }
                    .listSectionSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                query.isEmpty ? "Пока нет чатов" : "Ничего не найдено",
                systemImage: query.isEmpty
                    ? "bubble.left.and.bubble.right" : "magnifyingglass"
            )
        } description: {
            Text(
                query.isEmpty
                    ? "Отправьте первое сообщение — чат появится здесь."
                    : "Попробуйте другой запрос."
            )
        }
        .frame(maxWidth: .infinity, minHeight: 260)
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
        VStack(spacing: 2) {
            footerButton(
                "Настройки",
                systemImage: "gearshape",
                action: onOpenSettings
            )
            footerButton(
                "Показатели",
                systemImage: "gauge.with.dots.needle.67percent",
                action: onOpenMetrics
            )
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(alignment: .top) {
            Divider()
        }
    }

    private func footerButton(
        _ title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .regular))
                    .frame(width: 22)
                    .foregroundStyle(.secondary)

                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarRowButtonStyle())
    }

    // MARK: - Data

    private var groups: [ConversationGroup] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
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
            return "Сегодня"
        case 1:
            return "Вчера"
        case 2...7:
            return "Предыдущие 7 дней"
        case 8...30:
            return "Предыдущие 30 дней"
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

// MARK: - Row

private struct ConversationRow: View {
    let title: String
    let isCurrent: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(background)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        #if os(macOS)
            .onHover { isHovering = $0 }
        #endif
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.12), value: isCurrent)
    }

    private var background: Color {
        if isCurrent { return Color.primary.opacity(0.09) }
        if isHovering { return Color.primary.opacity(0.05) }
        return .clear
    }
}

// MARK: - Button style

private struct SidebarRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.08 : 0))
            )
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - Models

private struct ConversationGroup: Identifiable {
    let title: String
    let conversations: [StoredConversation]

    var id: String { title }
}

extension Color {
    /// Sidebar surface, distinct from the transcript behind it.
    static var sidebarBackground: Color {
        #if os(iOS)
            Color(uiColor: .secondarySystemBackground)
        #elseif os(macOS)
            Color(nsColor: .windowBackgroundColor)
        #else
            Color.primary.opacity(0.02)
        #endif
    }
}