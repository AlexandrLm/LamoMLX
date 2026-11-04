import SwiftUI

// MARK: - Row

struct ConversationRow: View {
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

struct SidebarRowButtonStyle: ButtonStyle {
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

struct ConversationGroup: Identifiable {
    let title: String
    let conversations: [StoredConversation]

    var id: String { title }
}
