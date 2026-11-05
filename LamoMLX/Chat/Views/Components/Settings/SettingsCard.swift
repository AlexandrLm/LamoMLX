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
                header
                content
            }
            .padding(16)
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 15)

            Text(title)
                .font(.system(.subheadline, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)

            if let info {
                SettingsInfoButton(help: info, side: 16)
            }

            Spacer(minLength: 8)

            if let subtitle {
                Text(subtitle)
                    .font(.system(.caption2, design: .monospaced))
                    .tracking(0.4)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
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
    let title: String
    let summary: String
    let status: SettingsHeroStatus?
    private let chips: Chips

    init(
        eyebrow: String,
        title: String,
        summary: String,
        status: SettingsHeroStatus? = nil,
        @ViewBuilder chips: () -> Chips
    ) {
        self.eyebrow = eyebrow
        self.title = title
        self.summary = summary
        self.status = status
        self.chips = chips()
    }

    var body: some View {
        CardSurface(cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 12) {
                eyebrowRow

                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.system(.title2, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(summary)
                        .font(.system(.footnote))
                        .foregroundStyle(LAMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { chips }
                    VStack(alignment: .leading, spacing: 6) { chips }
                }
            }
            .padding(16)
        }
    }

    private var eyebrowRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(
                        status?.isActive == true
                            ? LAMColor.accent : LAMColor.textTertiary
                    )
                    .frame(width: 5, height: 5)

                Text(eyebrow)
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let status {
                statusPill(status)
                    .layoutPriority(1)
            }
        }
    }

    private func statusPill(_ status: SettingsHeroStatus) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(status.isActive ? LAMColor.accent : LAMColor.textTertiary)
                .frame(width: 4, height: 4)

            Text(status.label)
                .font(.system(.caption2, design: .monospaced, weight: .medium))
                .tracking(0.8)
                .textCase(.uppercase)
                .lineLimit(1)
        }
        .foregroundStyle(status.tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(LAMColor.surfaceMuted, in: Capsule())
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
        .fixedSize(horizontal: true, vertical: false)
    }
}
