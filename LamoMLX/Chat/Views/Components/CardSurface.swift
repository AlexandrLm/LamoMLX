import SwiftUI

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

/// One visual language for the settings and metrics sheets: grouped page
/// background, opaque cards with a hairline border and a very soft shadow.
struct CardSurface<Content: View>: View {
    var cornerRadius: CGFloat = 22
    let content: Content

    init(cornerRadius: CGFloat = 22, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.cardFill)
                    .shadow(color: Color.black.opacity(0.05), radius: 10, y: 3)
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.cardStroke, lineWidth: 0.5)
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
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
            }

            Text(title)
                .font(.subheadline.weight(.semibold))

            Spacer(minLength: 8)

            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
    }
}

/// Small caption that splits a dense card into scannable groups.
struct CardSectionLabel: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(.tertiary)
    }
}

extension Color {
    /// Page background behind cards.
    static var screenBackground: Color {
        #if os(iOS)
            Color(uiColor: .systemGroupedBackground)
        #elseif os(macOS)
            Color(nsColor: .underPageBackgroundColor)
        #else
            Color.primary.opacity(0.03)
        #endif
    }

    /// Opaque card fill so blocks stay readable in both appearances.
    static var cardFill: Color {
        #if os(iOS)
            Color(uiColor: .secondarySystemGroupedBackground)
        #elseif os(macOS)
            Color(nsColor: .controlBackgroundColor)
        #else
            Color.primary.opacity(0.04)
        #endif
    }

    static var cardStroke: Color {
        Color.primary.opacity(0.06)
    }
}
