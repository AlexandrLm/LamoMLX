import SwiftUI

// MARK: - Row

/// Строка чата в боковой панели. Открытый чат выделен «приподнятой»
/// поверхностью с тонкой рамкой и вертикальным индикатором; остальные
/// строки тихие и оживают при наведении и нажатии.
struct ConversationRow: View {
    let title: String
    let isCurrent: Bool
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                indicator

                Text(title)
                    .font(isCurrent ? LAMFont.label(14) : LAMFont.body(14))
                    .foregroundStyle(isCurrent ? LAMColor.textPrimary : LAMColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .frame(minHeight: 40)
            .background(shape.fill(fill))
            .overlay(
                shape.strokeBorder(
                    isCurrent ? LAMColor.border : Color.clear,
                    lineWidth: 0.75
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(ConversationRowButtonStyle())
        // Наведение работает и на macOS, и на iPad с указателем.
        .onHover { isHovering = $0 }
        .opacity(isEnabled ? 1 : 0.5)
        .lamAnimation(.easeOut(duration: 0.14), value: isHovering)
        .lamAnimation(.snappy(duration: 0.22), value: isCurrent)
        .lamAnimation(.easeOut(duration: 0.2), value: isEnabled)
    }

    /// Индикатор растёт из точки, когда чат становится открытым. `accent`
    /// сохраняет брендовый зелёный читаемым и на светлом фоне.
    private var indicator: some View {
        Capsule()
            .fill(LAMColor.accent)
            .frame(width: 3, height: 16)
            .scaleEffect(y: isCurrent ? 1 : 0.2)
            .opacity(isCurrent ? 1 : 0)
    }

    /// Открытый чат — поверхность; наведение — лёгкая подсветка. Подсветка
    /// строится от цвета текста, чтобы быть заметной и в светлой, и в тёмной
    /// теме (`surfaceMuted` в тёмной теме совпадает с фоном панели).
    private var fill: Color {
        if isCurrent { return LAMColor.surface }
        if isHovering { return LAMColor.textPrimary.opacity(0.05) }
        return .clear
    }
}

/// Нажатие: лёгкое затемнение и сжатие, без смены раскладки.
private struct ConversationRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LAMColor.textPrimary.opacity(configuration.isPressed ? 0.07 : 0))
            }
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Models

struct ConversationGroup: Identifiable {
    let title: String
    let conversations: [StoredConversation]

    var id: String { title }
}