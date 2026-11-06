import SwiftUI

/// Card shell with a header and an optional footnote. Metrics and benchmark
/// screens share it; only padding and inner spacing vary.
struct InfoCard<Content: View>: View {
    let title: String
    let icon: String?
    let subtitle: String?
    let footer: String?
    let padding: CGFloat
    let contentSpacing: CGFloat?
    private let content: Content

    init(
        title: String,
        icon: String? = nil,
        subtitle: String? = nil,
        footer: String? = nil,
        padding: CGFloat = 16,
        contentSpacing: CGFloat? = 12,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.footer = footer
        self.padding = padding
        self.contentSpacing = contentSpacing
        self.content = content()
    }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(title: title, icon: icon, subtitle: subtitle)

                if let contentSpacing {
                    VStack(spacing: contentSpacing) {
                        content
                    }
                } else {
                    content
                }

                if let footer {
                    VStack(alignment: .leading, spacing: 12) {
                        LAMDivider()

                        Text(footer)
                            .font(LAMFont.mono(9.5))
                            .foregroundStyle(LAMColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(padding)
        }
    }
}
