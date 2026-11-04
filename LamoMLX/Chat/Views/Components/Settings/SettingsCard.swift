import SwiftUI

/// A quiet settings block. Cards keep long screens scannable without turning
/// every control into a separate visual element.
struct SettingsCard<Content: View>: View {
    let title: String
    let icon: String
    let subtitle: String?
    let content: Content

    init(
        title: String,
        icon: String,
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
            VStack(alignment: .leading, spacing: 16) {
                CardHeader(title: title, icon: icon, subtitle: subtitle)
                content
            }
            .padding(18)
        }
    }
}
