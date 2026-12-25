import SwiftUI

// MARK: - Row

/// A chat row in the sidebar. The open chat has a raised surface with a thin
/// border and a vertical indicator; the other rows are quiet and react to
/// hovering and pressing.
struct ConversationRow: View {
    let title: String
    let isCurrent: Bool
    /// SF Symbol before the title; notebooks differ from chats by it.
    var icon: String? = nil
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                indicator

                if let icon {
                    Image(systemName: icon)
                        .font(LAMFont.icon(.regular, .regular))
                        .foregroundStyle(isCurrent ? LAMColor.textPrimary : LAMColor.textTertiary)
                }

                Text(title)
                    .font(isCurrent ? LAMFont.rowTitle : LAMFont.row)
                    .foregroundStyle(isCurrent ? LAMColor.textPrimary : LAMColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .frame(minHeight: 44)
            .background(shape.fill(fill))
            .overlay(
                shape.strokeBorder(
                    isCurrent ? LAMColor.border : Color.clear,
                    lineWidth: LAMStroke.hairline
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.lamRow(in: .rounded(LAMRadius.control)))
        // Hovering works on macOS and on an iPad with a pointer.
        .onHover { isHovering = $0 }
        .opacity(isEnabled ? 1 : LAMOpacity.disabled)
        .lamAnimation(LAMMotion.press, value: isHovering)
        .lamAnimation(LAMMotion.move, value: isCurrent)
        .lamAnimation(LAMMotion.fade, value: isEnabled)
    }

    /// The indicator grows out of a dot when the chat opens. `accent` keeps the
    /// brand green readable on a light background too.
    private var indicator: some View {
        Capsule()
            .fill(LAMColor.accent)
            .frame(width: 3, height: 16)
            .scaleEffect(y: isCurrent ? 1 : 0.2)
            .opacity(isCurrent ? 1 : 0)
    }

    /// The open chat is a surface, hovering is a light highlight. The highlight
    /// derives from the text colour to be visible in both appearances
    /// (`surfaceMuted` equals the panel background in the dark one).
    private var fill: Color {
        if isCurrent { return LAMColor.surface }
        if isHovering { return LAMColor.textPrimary.opacity(0.05) }
        return .clear
    }
}

// MARK: - Models

struct ConversationGroup: Identifiable {
    let title: String
    let conversations: [StoredConversation]

    var id: String { title }
}