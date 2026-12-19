import SwiftUI

/// A quiet settings block. Cards keep long screens scannable without turning
/// every control into a separate visual element.
struct SettingsCard<Content: View>: View {
    let title: String
    let icon: String
    let subtitle: String?
    let info: SettingsHelp?
    /// Row gap inside the card; cards made only of toggles pass a tighter
    /// value so the switch rows do not float in empty space.
    let spacing: CGFloat
    let verticalPadding: CGFloat
    let content: Content

    init(
        title: String,
        icon: String,
        subtitle: String? = nil,
        info: SettingsHelp? = nil,
        spacing: CGFloat = 14,
        verticalPadding: CGFloat = 16,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.info = info
        self.spacing = spacing
        self.verticalPadding = verticalPadding
        self.content = content()
    }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: spacing) {
                CardHeader(title: title, icon: icon, subtitle: subtitle, info: info)
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, verticalPadding)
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

/// One label/value cell in the fact grid shared by the notebook settings
/// screens: a muted tile with an uppercase micro label over the value.
struct SettingsFactTile: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(LAMFont.micro(9))
                .tracking(0.6)
                .textCase(.uppercase)
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
            Text(value)
                .font(LAMFont.body(12))
                .foregroundStyle(LAMColor.textPrimary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LAMColor.surfaceMuted)
        )
        .accessibilityElement(children: .combine)
    }
}
