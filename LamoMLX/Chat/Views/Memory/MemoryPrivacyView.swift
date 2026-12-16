import SwiftUI

@MainActor
struct MemoryPrivacyView: View {
    let model: ChatModel
    @State private var showsClear = false

    private var memory: MemoryController { model.memory }

    private var hasData: Bool {
        memory.stats.total > 0 || memory.stats.chunks > 0
            || memory.stats.pendingJobs > 0 || memory.stats.failedJobs > 0
    }

    var body: some View {
        SettingsScreen(title: String(localized: "Приватность памяти")) {
            VStack(spacing: 10) {
                heroCard
                explanationCard
                clearCard
            }
        }
    }

    private var heroCard: some View {
        SettingsHeroCard(
            eyebrow: String(localized: "Память"),
            icon: "lock.shield",
            title: String(localized: "Приватность"),
            summary: String(
                localized: "Что лежит в памяти, что отбрасывает фильтр и что удалит очистка."
            ),
            status: SettingsHeroStatus(
                label: memory.isAvailable
                    ? String(localized: "хранится локально")
                    : String(localized: "недоступна"),
                tint: memory.isAvailable ? LAMColor.accent : LAMColor.textTertiary,
                isActive: memory.isAvailable
            )
        ) {
            LAMTag(text: String(localized: "\(memory.stats.total) фактов"))
                .fixedSize()
            LAMTag(text: MetricsFormatter.bytes(Int(memory.stats.databaseBytes)))
                .fixedSize()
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
                    localized: "Память работает как архив: она не добавляется к ответам автоматически. Автоматический фильтр отбрасывает типовые пароли, платёжные данные, точные адреса, медицинские сведения и биометрию. Это эвристика, а не абсолютная гарантия — проверяйте сохранённое и удаляйте лишнее."
                )
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)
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
                    localized: "Будет удалено \(memory.stats.total) воспоминаний, \(memory.stats.chunks) фрагментов диалогов, \(memory.stats.pendingJobs + memory.stats.failedJobs) задач памяти и векторы. История чатов останется."
                )
            )
            .font(LAMFont.mono(10.5))
            .foregroundStyle(LAMColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            Button(role: .destructive) {
                showsClear = true
            } label: {
                Label(String(localized: "Очистить всю память"), systemImage: "trash")
            }
            .buttonStyle(LAMDangerButtonStyle())
            .disabled(!hasData)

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
