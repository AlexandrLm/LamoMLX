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

/// A section intro shared by settings detail screens. It names the area, says
/// what the controls below change and carries the current state as chips.
struct SettingsHeroCard<Chips: View>: View {
    let eyebrow: String
    let icon: String?
    let title: String
    let summary: String
    let status: SettingsHeroStatus?
    private let chips: Chips

    init(
        eyebrow: String,
        icon: String? = nil,
        title: String,
        summary: String,
        status: SettingsHeroStatus? = nil,
        @ViewBuilder chips: () -> Chips
    ) {
        self.eyebrow = eyebrow
        self.icon = icon
        self.title = title
        self.summary = summary
        self.status = status
        self.chips = chips()
    }

    var body: some View {
        CardSurface(cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 12) {
                eyebrowRow
                titleBlock

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { chips }
                    VStack(alignment: .leading, spacing: 6) { chips }
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private var titleBlock: some View {
        if let icon {
            HStack(alignment: .top, spacing: 12) {
                LAMIconTile(systemName: icon, side: 40)
                titleText
            }
        } else {
            titleText
        }
    }

    private var titleText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(.title3, weight: .semibold))
                .foregroundStyle(LAMColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(summary)
                .font(.system(.footnote))
                .foregroundStyle(LAMColor.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var eyebrowRow: some View {
        CardEyebrow(label: eyebrow) {
            LAMSignalDot(
                color: status?.isActive == true ? LAMColor.accent : LAMColor.textTertiary,
                diameter: 5,
                pulses: false
            )
        } trailing: {
            if let status {
                statusPill(status)
            }
        }
    }

    private func statusPill(_ status: SettingsHeroStatus) -> some View {
        LAMBadge(
            text: status.label,
            tint: status.isActive ? LAMColor.textPrimary : status.tint,
            fill: status.isActive ? .tinted(LAMColor.accent) : .solid(LAMColor.surfaceMuted),
            borderTint: status.isActive ? LAMColor.accent.opacity(0.30) : LAMColor.border,
            leading: .dot(status.isActive ? LAMColor.accent : LAMColor.textTertiary),
            tracking: 0.8
        )
    }
}
