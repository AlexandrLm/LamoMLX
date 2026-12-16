import SwiftUI

/// What a notice is about. The role owns icon and tint, so an inline warning
/// cannot end up gray while the next one is orange.
enum LAMBannerRole {
    case info
    case success
    case warning
    case danger

    var tint: Color {
        switch self {
        case .info: LAMColor.textSecondary
        case .success: LAMColor.accent
        case .warning: LAMColor.warning
        case .danger: LAMColor.danger
        }
    }

    var icon: String {
        switch self {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .danger: "xmark.octagon.fill"
        }
    }
}

/// Shared chrome for inline notices: rounded panel, tinted wash and hairline.
/// `role` nil keeps the quiet neutral panel used by status banners.
struct LAMBannerShell<Content: View>: View {
    var role: LAMBannerRole?
    var cornerRadius: CGFloat = LAMRadius.chip
    private let content: Content

    init(
        role: LAMBannerRole? = nil,
        cornerRadius: CGFloat = LAMRadius.chip,
        @ViewBuilder content: () -> Content
    ) {
        self.role = role
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(role.map { LAMColor.wash($0.tint, 0.08) } ?? LAMColor.surfaceMuted)
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        role.map { LAMColor.wash($0.tint, 0.25) } ?? LAMColor.border,
                        lineWidth: 0.75
                    )
            }
    }
}

/// One notice line. Use `.panel` inside cards and lists, `.inline` where the
/// notice sits inside another control, such as the composer.
struct LAMBanner: View {
    enum Style {
        case panel
        case inline
    }

    let role: LAMBannerRole
    let message: String
    var title: String?
    var icon: String?
    var style: Style = .panel

    var body: some View {
        switch style {
        case .panel: panel
        case .inline: inline
        }
    }

    private var panel: some View {
        LAMBannerShell(role: role) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: icon ?? role.icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(role.tint)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 2) {
                    if let title {
                        Text(title)
                            .font(LAMFont.label(11.5))
                            .foregroundStyle(LAMColor.textPrimary)

                        Text(message)
                            .font(LAMFont.micro(10.5))
                            .foregroundStyle(LAMColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(message)
                            .font(LAMFont.label(11.5))
                            .foregroundStyle(LAMColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var inline: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon ?? role.icon)
                .font(.system(size: 9))

            Text(message)
                .font(LAMFont.micro(10))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(role.tint)
        .accessibilityElement(children: .combine)
    }
}
