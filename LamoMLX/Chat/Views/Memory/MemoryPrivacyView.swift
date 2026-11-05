import SwiftUI

@MainActor
struct MemoryPrivacyView: View {
    let model: ChatModel
    @State private var showsClear = false

    private var memory: MemoryController { model.memory }

    var body: some View {
        SettingsScreen(title: String(localized: "Приватность памяти")) {
            VStack(spacing: 12) {
                explanationCard
                chatScopeCard
                clearCard
            }
        }
    }

    private var explanationCard: some View {
        SettingsCard(
            title: String(localized: "Что хранится"),
            icon: "lock.shield",
            subtitle: String(localized: "только на устройстве")
        ) {
            Text(
                String(
                    localized: "Воспоминания, фрагменты диалогов, источники и векторы лежат в отдельной базе в контейнере приложения. Ничего не отправляется на серверы. История чатов хранится отдельно и не удаляется вместе с памятью."
                )
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            LAMDivider()

            Text(
                String(
                    localized: "Автоматическое извлечение не сохраняет пароли, платёжные данные, документы, точные адреса, медицинские сведения и биометрию. Явная команда «Запомни» спрашивает подтверждение."
                )
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var chatScopeCard: some View {
        SettingsCard(
            title: String(localized: "Область действия"),
            icon: "bubble.left.and.bubble.right",
            subtitle: nil
        ) {
            HStack {
                Text(String(localized: "Память в этом чате"))
                    .font(LAMFont.body(14))
                Spacer()
                Text(
                    model.currentConversationID == nil
                        ? String(localized: "нет сохранённого чата")
                        : (model.isMemoryEnabledForCurrentChat ? String(localized: "включена") : String(localized: "выключена"))
                )
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
            }

            if model.currentConversationID != nil {
                Toggle(
                    String(localized: "Использовать память в этом чате"),
                    isOn: Binding(
                        get: { model.isMemoryEnabledForCurrentChat },
                        set: { model.setMemoryEnabledForCurrentChat($0) }
                    )
                )
                .font(LAMFont.body(14))
                .tint(LAMColor.accent)
                .disabled(!memory.settings.isEnabled)
            }

            Text(
                String(localized: "Локальный переключатель не меняет глобальную настройку и не удаляет уже сохранённое.")
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var clearCard: some View {
        SettingsCard(
            title: String(localized: "Очистка"),
            icon: "trash",
            subtitle: String(localized: "\(memory.stats.total.formatted()) всего")
        ) {
            Text(
                String(
                    localized: "Будет удалено \(memory.stats.total) воспоминаний, \(memory.stats.chunks) фрагментов диалогов, \(memory.stats.pendingJobs) задач в очереди и векторы. История чатов останется."
                )
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            Button(role: .destructive) {
                showsClear = true
            } label: {
                Label(String(localized: "Очистить всю память"), systemImage: "trash")
                    .font(LAMFont.label(13))
                    .foregroundStyle(LAMColor.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(memory.stats.total == 0)

            if memory.stats.pendingJobs > 0 {
                Text(String(localized: "Задачи в очереди будут отменены."))
                    .font(LAMFont.micro(9))
                    .foregroundStyle(LAMColor.textTertiary)
            }
        }
        .confirmationDialog(
            String(localized: "Очистить всю память?"),
            isPresented: $showsClear,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Удалить всё"), role: .destructive) {
                Task { await memory.clearAll() }
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        } message: {
            Text(String(localized: "Это действие нельзя отменить. История чатов не изменится."))
        }
    }
}
