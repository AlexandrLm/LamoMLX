import SwiftUI

/// A quiet settings block. Cards keep long screens scannable without turning
/// every control into a separate visual element.
struct SettingsCard<Content: View>: View {
    let title: String
    let icon: String
    let subtitle: String?
    let info: SettingsHelp?
    let content: Content

    init(
        title: String,
        icon: String,
        subtitle: String? = nil,
        info: SettingsHelp? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.info = info
        self.content = content()
    }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(title: title, icon: icon, subtitle: subtitle, info: info)
                content
            }
            .padding(16)
        }
    }
}

/// Status capsule shown in a settings hero: current state in one word.
struct SettingsHeroStatus {
    let label: String
    var tint: Color = LAMColor.textSecondary
    var isActive = false
}

/// A section intro shared by settings detail screens: what the screen
/// changes and its state, in one compact card. The navigation bar already
/// names the screen, so there is no eyebrow repeating it, and chips are for
/// facts that appear nowhere else on the screen.
struct SettingsHeroCard<Chips: View>: View {
    let icon: String
    let title: String
    let summary: String
    let status: SettingsHeroStatus?
    private let hasChips: Bool
    private let chips: Chips

    init(
        icon: String,
        title: String,
        summary: String,
        status: SettingsHeroStatus? = nil,
        @ViewBuilder chips: () -> Chips
    ) {
        self.icon = icon
        self.title = title
        self.summary = summary
        self.status = status
        self.hasChips = true
        self.chips = chips()
    }

    var body: some View {
        CardSurface(cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    LAMIconTile(systemName: icon, side: 36)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(title)
                                .font(.system(.headline, weight: .semibold))
                                .foregroundStyle(LAMColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 4)

                            if let status {
                                statusPill(status)
                            }
                        }

                        Text(summary)
                            .font(.system(.footnote))
                            .foregroundStyle(LAMColor.textSecondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if hasChips {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { chips }
                        VStack(alignment: .leading, spacing: 6) { chips }
                    }
                    .padding(.leading, 48)
                }
            }
            .padding(14)
        }
        .accessibilityElement(children: .combine)
    }

    private func statusPill(_ status: SettingsHeroStatus) -> some View {
        LAMBadge(
            text: status.label,
            tint: status.isActive ? LAMColor.textPrimary : status.tint,
            fill: status.isActive ? .tinted(LAMColor.accent) : .solid(LAMColor.surfaceMuted),
            borderTint: status.isActive ? LAMColor.accent.opacity(0.30) : LAMColor.border,
            leading: .dot(status.isActive ? LAMColor.accent : LAMColor.textTertiary),
            size: .compact,
            tracking: 0.8
        )
    }
}

extension SettingsHeroCard where Chips == EmptyView {
    init(icon: String, title: String, summary: String, status: SettingsHeroStatus? = nil) {
        self.icon = icon
        self.title = title
        self.summary = summary
        self.status = status
        self.hasChips = false
        self.chips = EmptyView()
    }
}
