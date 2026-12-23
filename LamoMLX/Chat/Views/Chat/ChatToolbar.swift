import SwiftUI

/// The chat toolbar: menu, model switcher and new chat. Keeps no state of its
/// own: everything comes in as parameters and closures.
struct ChatToolbar: ToolbarContent {
    let model: ChatModel
    let showsSidebar: Bool
    let onToggleSidebar: () -> Void
    let onSwitchModel: () -> Void
    let onNewChat: () -> Void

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
            Button(action: onNewChat) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
            }
            .disabled(model.isBusy)
            #if os(iOS)
                .keyboardShortcut("n", modifiers: .command)
            #endif
            .help(String(localized: "Новый чат"))
            .accessibilityLabel(String(localized: "Новый чат"))
        }
    }
}
