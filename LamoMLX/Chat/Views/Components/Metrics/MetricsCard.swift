import SwiftUI

struct MetricsCard<Content: View>: View {
    let title: String
    let icon: String?
    let subtitle: String?
    let content: Content

    init(
        title: String,
        icon: String? = nil,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(title: title, icon: icon, subtitle: subtitle)

                VStack(spacing: 12) {
                    content
                }
            }
            .padding(16)
        }
    }
}
