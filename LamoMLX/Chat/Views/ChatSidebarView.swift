import SwiftUI

/// Flat, technical navigation: dot-matrix identity, hairline rules and a
/// single signal accent for the open conversation.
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
            actions
            chatList(groups)
            footer
        }
        .background(LAMColor.sidebar.ignoresSafeArea())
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
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 9) {
                LAMWordmark(
                    dotSize: 3.1,
                    spacing: 2.6,
                    isLive: model.isGenerating,
                    animates: true
                )

                LAMStatusCaption(text: statusText, isActive: isActive)
            }

            Spacer(minLength: 8)

            Button(action: onClose) {
                Image(systemName: closeIcon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle().fill(LAMColor.surfaceMuted)
                    )
                    .overlay(
                        Circle().strokeBorder(LAMColor.border, lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Закрыть меню")
            .padding(.top, 2)
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 16)
    }

    private var statusText: String {
        switch model.phase {
        case .idle:
            return "ожидание"
        case .downloading(let progress):
            return "загрузка \(Int(progress * 100))%"
        case .loading:
            return "загрузка модели"
        case .failed:
            return "ошибка"
        case .ready:
            return model.isGenerating ? "генерация" : "локально"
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
        VStack(spacing: 8) {
            Button(action: onNewChat) {
                HStack(spacing: 9) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 16)

                    Text("Новый чат")
                        .font(LAMFont.body(14))

                    Spacer(minLength: 8)

                    Text("⌘N")
                        .font(LAMFont.micro(9))
                        .foregroundStyle(LAMColor.textTertiary)
                }
                .foregroundStyle(LAMColor.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(
                    RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                        .fill(LAMColor.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                        .strokeBorder(LAMColor.border, lineWidth: 0.75)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy)
            .opacity(model.isBusy ? 0.4 : 1)
            .accessibilityLabel("Новый чат")

            searchField
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LAMColor.textTertiary)

            TextField("Поиск по чатам", text: $query)
                .textFieldStyle(.plain)
                .font(LAMFont.body(13))
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(LAMColor.textTertiary)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Очистить поиск")
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous)
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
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
                            .font(LAMFont.micro(9))
                            .tracking(1.2)
                            .textCase(.uppercase)
                            .foregroundStyle(LAMColor.textTertiary)
                            .padding(.leading, 10)
                            .padding(.top, 4)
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
        VStack(spacing: 12) {
            LAMWordmark(
                dotSize: 2.2,
                spacing: 2,
                color: LAMColor.textTertiary,
                showsSignal: false
            )
            .opacity(0.8)

            VStack(spacing: 4) {
                Text(query.isEmpty ? "Пока нет чатов" : "Ничего не найдено")
                    .font(LAMFont.label(13))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(
                    query.isEmpty
                        ? "Отправьте первое сообщение — чат появится здесь."
                        : "Попробуйте другой запрос."
                )
                .font(LAMFont.mono(10.5))
                .foregroundStyle(LAMColor.textTertiary)
                .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240)
        .padding(.horizontal, 20)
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
        VStack(spacing: 0) {
            LAMDivider()

            VStack(spacing: 1) {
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
            .padding(.vertical, 8)

            LAMDivider()

            HStack(spacing: 6) {
                LAMStatusCaption(text: "on device", isActive: model.isReady)

                Spacer(minLength: 6)

                Text(model.variant.shortTitle)
                    .font(LAMFont.micro(9))
                    .tracking(0.5)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func footerButton(
        _ title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .regular))
                    .frame(width: 18)
                    .foregroundStyle(LAMColor.textSecondary)

                Text(title)
                    .font(LAMFont.body(13.5))
                    .foregroundStyle(LAMColor.textPrimary)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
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
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(isCurrent ? LAMColor.signal : Color.clear)
                    .frame(width: 2, height: 14)

                Text(title)
                    .font(LAMFont.body(14))
                    .foregroundStyle(isCurrent ? LAMColor.textPrimary : LAMColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(background)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        #if os(macOS)
            .onHover { isHovering = $0 }
        #endif
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.12), value: isCurrent)
    }

    private var background: Color {
        if isCurrent { return LAMColor.surface }
        if isHovering { return LAMColor.surfaceMuted }
        return .clear
    }
}

// MARK: - Button style

private struct SidebarRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LAMColor.surfaceMuted.opacity(
                            configuration.isPressed ? 1 : 0
                        )
                    )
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
    static var sidebarBackground: Color { LAMColor.sidebar }
}
