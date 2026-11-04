import SwiftUI

@MainActor
struct MemoryPrivacyView: View {
    let model: ChatModel
    @State private var showsClear = false

    private var memory: MemoryController { model.memory }

    var body: some View {
        SettingsScreen(title: "Приватность памяти") {
            VStack(spacing: 12) {
                explanationCard
                chatScopeCard
                clearCard
            }
        }
    }

    private var explanationCard: some View {
        SettingsCard(
            title: "Что хранится",
            icon: "lock.shield",
            subtitle: "только на устройстве"
        ) {
            Text(
                "Воспоминания, источники и векторы лежат в отдельной базе в контейнере приложения. "
                + "Ничего не отправляется на серверы. История чатов хранится отдельно и не удаляется вместе с памятью."
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            LAMDivider()

            Text(
                "Автоматическое извлечение не сохраняет пароли, платёжные данные, документы, точные адреса, "
                + "медицинские сведения и биометрию. Явная команда «Запомни» спрашивает подтверждение."
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var chatScopeCard: some View {
        SettingsCard(
            title: "Область действия",
            icon: "bubble.left.and.bubble.right",
            subtitle: nil
        ) {
            HStack {
                Text("Память в этом чате")
                    .font(LAMFont.body(14))
                Spacer()
                Text(
                    model.currentConversationID == nil
                        ? "нет сохранённого чата"
                        : (model.isMemoryEnabledForCurrentChat ? "включена" : "выключена")
                )
                .font(LAMFont.mono(10))
                .foregroundStyle(LAMColor.textTertiary)
            }

            if model.currentConversationID != nil {
                Toggle(
                    "Использовать память в этом чате",
                    isOn: Binding(
                        get: { model.isMemoryEnabledForCurrentChat },
                        set: { model.setMemoryEnabledForCurrentChat($0) }
                    )
                )
                .font(LAMFont.body(14))
                .tint(LAMColor.signal)
                .disabled(!memory.settings.isEnabled)
            }

            Text(
                "Локальный переключатель не меняет глобальную настройку и не удаляет уже сохранённое."
            )
            .font(LAMFont.mono(10))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var clearCard: some View {
        SettingsCard(
            title: "Очистка",
            icon: "trash",
            subtitle: "\(memory.stats.total.formatted()) всего"
        ) {
            Text(
                "Будет удалено \(memory.stats.total.formatted()) воспоминаний, "
                + "\(memory.stats.pendingJobs.formatted()) задач в очереди и векторы. "
                + "История чатов останется."
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            Button(role: .destructive) {
                showsClear = true
            } label: {
                Label("Очистить всю память", systemImage: "trash")
                    .font(LAMFont.label(13))
                    .foregroundStyle(LAMColor.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(memory.stats.total == 0)

            if memory.stats.pendingJobs > 0 {
                Text("Задачи в очереди будут отменены.")
                    .font(LAMFont.micro(9))
                    .foregroundStyle(LAMColor.textTertiary)
            }
        }
        .confirmationDialog(
            "Очистить всю память?",
            isPresented: $showsClear,
            titleVisibility: .visible
        ) {
            Button("Удалить всё", role: .destructive) {
                Task { await memory.clearAll() }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Это действие нельзя отменить. История чатов не изменится.")
        }
    }
}
