import SwiftUI

/// Empty state for the chat list, with a different prompt while searching.
struct SidebarEmptyState: View {
    let activeQuery: String

    var body: some View {
        EmptyStateCard(
            icon: activeQuery.isEmpty
                ? "bubble.left.and.bubble.right" : "magnifyingglass",
            title: activeQuery.isEmpty
                ? String(localized: "Пока нет чатов")
                : String(localized: "Ничего не найдено"),
            message: activeQuery.isEmpty
                ? String(localized: "Отправьте первое сообщение — чат появится здесь.")
                : String(localized: "Попробуйте другой запрос."),
            size: .compact
        )
    }
}
