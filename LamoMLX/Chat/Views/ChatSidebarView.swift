import SwiftUI

/// ChatGPT-style sidebar: identity at the top, one-tap new chat, search,
/// conversations grouped by date, and settings/metrics pinned to the bottom.
struct ChatSidebarView: View {
    let model: ChatModel
    let onNewChat: () -> Void
    let onOpenConversation: (UUID) -> Void
    let onOpenSettings: () -> Void
    let onOpenMetrics: () -> Void
    let onClose: () -> Void

    @State private var query = ""
    @State private var hoveredConversationID: UUID?
    @State private var pendingDeletion: StoredConversation?
    @State private var showsDeleteConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            header
            newChatButton
            searchField
            chatList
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
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 27, height: 27)

            Text(ChatModel.appTitle)
                .font(.headline)

            Spacer(minLength: 8)

            Button(action: onClose) {
                Image(systemName: closeIcon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.06), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Свернуть меню")
        }
        .padding(.horizontal, 13)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    // MARK: - New chat

    private var newChatButton: some View {
        Button(action: onNewChat) {
            HStack(spacing: 9) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tint)

                Text("Новый чат")
                    .font(.subheadline.weight(.medium))

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                Color.primary.opacity(0.055),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .opacity(model.isBusy ? 0.5 : 1)
        .padding(.horizontal, 10)
    }

    // MARK: - Search

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)

            TextField("Поиск", text: $query)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .autocorrectionDisabled()

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Очистить поиск")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .padding(.horizontal, 10)
        .padding(.top, 12)
    }

    // MARK: - Chats

    private var chatList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if groups.isEmpty {
                    emptyState
                } else {
                    ForEach(groups) { group in
                        Text(group.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.top, 14)
                            .padding(.bottom, 4)

                        ForEach(group.conversations) { conversation in
                            row(conversation)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
        }
        .scrollIndicators(.hidden)
    }

    private func row(_ conversation: StoredConversation) -> some View {
        let isCurrent = conversation.id == model.currentConversationID
        let isHovered = hoveredConversationID == conversation.id

        return Button {
            onOpenConversation(conversation.id)
        } label: {
            HStack(spacing: 8) {
                Text(conversation.title)
                    .font(.subheadline)
                    .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if isCurrent {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isCurrent
                            ? Color.primary.opacity(0.08)
                            : (isHovered ? Color.primary.opacity(0.045) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .opacity(model.isBusy && !isCurrent ? 0.6 : 1)
        .onHover { isHovering in
            if isHovering {
                hoveredConversationID = conversation.id
            } else if hoveredConversationID == conversation.id {
                hoveredConversationID = nil
            }
        }
        .contextMenu {
            Button(role: .destructive) {
                pendingDeletion = conversation
                showsDeleteConfirmation = true
            } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var emptyState: some View {
        VStack(spacing: 7) {
            Image(systemName: query.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.quaternary)

            Text(query.isEmpty ? "Пока нет чатов" : "Ничего не найдено")
                .font(.callout.weight(.medium))

            Text(
                query.isEmpty
                    ? "Отправьте первое сообщение — чат появится здесь."
                    : "Попробуйте другой запрос."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 46)
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5)
                .padding(.bottom, 6)

            footerRow(
                icon: "slider.horizontal.3",
                title: "Настройки",
                detail: model.variant.title,
                action: onOpenSettings
            )

            footerRow(
                icon: "gauge.with.dots.needle.67percent",
                title: "Показатели",
                detail: "Память, скорость, энергия",
                action: onOpenMetrics
            )
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 8)
    }

    private func footerRow(
        icon: String,
        title: String,
        detail: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.medium))

                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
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

    private var closeIcon: String {
        #if os(iOS)
            "xmark"
        #else
            "sidebar.left"
        #endif
    }
}

private struct ConversationGroup: Identifiable {
    let title: String
    let conversations: [StoredConversation]

    var id: String { title }
}

extension Color {
    /// Opaque sidebar surface, slightly distinct from the transcript behind it.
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
