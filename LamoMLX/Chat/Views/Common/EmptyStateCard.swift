import SwiftUI

/// One empty state for the whole app: icon plate, title and a single clarifying
/// line. The sidebar uses the compact preset inside its list, settings screens
/// use the prominent one inside a card, so spacing and voice stay identical
/// instead of drifting per screen.
struct EmptyStateCard: View {
    enum Size {
        case compact
        case prominent
    }

    let icon: String
    let title: String
    let message: String
    var size: Size = .prominent

    private var iconSide: CGFloat { size == .compact ? 48 : 68 }
    private var glyphSize: CGFloat { size == .compact ? 18 : 23 }
    private var isCompact: Bool { size == .compact }

    var body: some View {
        VStack(spacing: isCompact ? 12 : 16) {
            iconPlate

            VStack(spacing: isCompact ? 5 : 6) {
                Text(title)
                    .font(isCompact ? LAMFont.label(13) : .system(.headline))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(message)
                    .font(isCompact ? LAMFont.mono(10.5) : .system(.footnote))
                    .foregroundStyle(
                        isCompact ? LAMColor.textTertiary : LAMColor.textSecondary
                    )
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: isCompact ? .infinity : 380)
        }
        .frame(maxWidth: .infinity, minHeight: isCompact ? 240 : nil)
        .padding(.vertical, isCompact ? 0 : 40)
        .padding(.horizontal, isCompact ? 20 : 24)
        .accessibilityElement(children: .combine)
    }

    private var iconPlate: some View {
        ZStack {
            Circle()
                .fill(LAMColor.surfaceMuted)
                .frame(width: iconSide, height: iconSide)

            Circle()
                .strokeBorder(LAMColor.border, lineWidth: 0.75)
                .frame(width: iconSide, height: iconSide)

            Image(systemName: icon)
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
        }
        .accessibilityHidden(true)
    }
}
