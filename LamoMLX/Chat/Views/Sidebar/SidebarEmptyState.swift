import SwiftUI

/// Empty state for the chat list, with a different prompt while searching.
struct SidebarEmptyState: View {
    let activeQuery: String

    var body: some View {
        VStack(spacing: 12) {
            Image(
                systemName: activeQuery.isEmpty
                    ? "bubble.left.and.bubble.right" : "magnifyingglass"
            )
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
}
