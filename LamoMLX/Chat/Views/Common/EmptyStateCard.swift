import SwiftUI

/// One empty state for the whole app: icon plate, title, a single clarifying
/// line and, when there is a next step, its button. Compact inside lists and
/// cards, prominent when it is the whole screen.
struct EmptyStateCard<Action: View>: View {
    let icon: String
    let title: String
    let message: String
    let size: EmptyStateSize
    private let action: Action

    init(
        icon: String, title: String, message: String, size: EmptyStateSize = .prominent,
        @ViewBuilder action: () -> Action
    ) {
        self.icon = icon
        self.title = title
        self.message = message
        self.size = size
        self.action = action()
    }

    private var iconSide: CGFloat { size == .compact ? 48 : 64 }
    private var isCompact: Bool { size == .compact }

    var body: some View {
        VStack(spacing: isCompact ? 12 : 16) {
            iconPlate

            VStack(spacing: 6) {
                Text(title)
                    .font(isCompact ? LAMFont.rowTitle : LAMFont.heading)
                    .foregroundStyle(LAMColor.textPrimary)

                Text(message)
                    .font(LAMFont.note)
                    .foregroundStyle(LAMColor.textSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)

            action
        }
        .frame(maxWidth: 380)
        .padding(.vertical, isCompact ? 32 : 40)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
    }

    private var iconPlate: some View {
        ZStack {
            Circle()
                .fill(LAMColor.surfaceMuted)
                .frame(width: iconSide, height: iconSide)

            Circle()
                .strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline)
                .frame(width: iconSide, height: iconSide)

            Image(systemName: icon)
                .font(LAMFont.icon(isCompact ? .large : .hero))
                .foregroundStyle(LAMColor.textSecondary)
        }
        .accessibilityHidden(true)
    }
}

extension EmptyStateCard where Action == EmptyView {
    init(icon: String, title: String, message: String, size: EmptyStateSize = .prominent) {
        self.init(icon: icon, title: title, message: message, size: size) { EmptyView() }
    }
}

enum EmptyStateSize {
    case compact
    case prominent
}
