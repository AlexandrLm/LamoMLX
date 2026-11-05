import SwiftUI

/// One visual language for the settings and metrics sheets: flat panels with
/// a hairline border. No shadows, gradients or glass.
struct CardSurface<Content: View>: View {
    var cornerRadius: CGFloat = LAMRadius.card
    let content: Content

    init(cornerRadius: CGFloat = LAMRadius.card, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LAMColor.surface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(LAMColor.border, lineWidth: 0.75)
            }
    }
}

struct CardHeader: View {
    let title: String
    let icon: String?
    let subtitle: String?

    init(title: String, icon: String? = nil, subtitle: String? = nil) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
    }

    var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 15)
            }

            Text(title)
                .font(.system(.subheadline, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)

            Spacer(minLength: 8)

            if let subtitle {
                Text(subtitle)
                    .font(.system(.caption2, design: .monospaced))
                    .tracking(0.4)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }
        }
    }
}

/// Small caption that splits a dense card into scannable groups.
struct CardSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(.caption2, design: .monospaced, weight: .medium))
            .tracking(1.3)
            .textCase(.uppercase)
            .foregroundStyle(LAMColor.textTertiary)
    }
}

extension Color {
    /// Page background behind cards.
    static var screenBackground: Color { LAMColor.background }
}
