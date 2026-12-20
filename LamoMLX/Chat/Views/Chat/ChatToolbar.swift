import SwiftUI

/// Панель инструментов чата: меню, переключатель модели, голосовой режим,
/// новый чат и показатели. Состояния не хранит: всё приходит параметрами и
/// замыканиями.
struct ChatToolbar: ToolbarContent {
    let model: ChatModel
    let showsSidebar: Bool
    let onToggleSidebar: () -> Void
    let onSwitchModel: () -> Void
    let onOpenVoice: () -> Void
    let onNewChat: () -> Void
    let onOpenMetrics: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button(action: onToggleSidebar) {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .accessibilityLabel(
                showsSidebar
                    ? String(localized: "Скрыть меню") : String(localized: "Показать меню")
            )
        }

        ToolbarItem(placement: .principal) {
            ModelSwitcher(model: model, onTap: onSwitchModel)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button(action: onOpenVoice) {
                Image(systemName: "waveform")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
            }
            .disabled(model.isBusy || model.isGenerating)
            .help(String(localized: "Голосовой режим"))
            .accessibilityLabel(String(localized: "Голосовой режим"))

            Button(action: onNewChat) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
            }
            .disabled(model.isBusy)
            .keyboardShortcut("n", modifiers: .command)
            .help(String(localized: "Новый чат"))
            .accessibilityLabel(String(localized: "Новый чат"))

            Button(action: onOpenMetrics) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
            }
            .help(String(localized: "Показатели"))
            .accessibilityLabel(String(localized: "Показатели"))
        }
    }
}
