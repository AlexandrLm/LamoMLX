import SwiftUI

/// Uppercase caption above a card title: a small status indicator, the label
/// and an optional trailing pill.
struct CardEyebrow<Leading: View, Trailing: View>: View {
    let label: String
    private let leading: Leading
    private let trailing: Trailing

    init(
        label: String,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.label = label
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                leading

                Text(label)
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            trailing
                .layoutPriority(1)
        }
    }
}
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
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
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

/// The one card header. `InfoCard`, `SettingsCard` and the hero card build on
/// it, so icon size, title face and the trailing caption cannot drift apart.
struct CardHeader: View {
    let title: String
    let icon: String?
    let subtitle: String?
    let info: SettingsHelp?

    init(
        title: String,
        icon: String? = nil,
        subtitle: String? = nil,
        info: SettingsHelp? = nil
    ) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.info = info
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

/// Section heading row built from `CardSectionLabel`: optional help button on
/// the left, contextual value or badge on the trailing edge. Keeps settings,
/// generation cards and the model picker aligned.
struct CardSectionHeader<Trailing: View>: View {
    let title: String
    let help: SettingsHelp?
    let spacing: CGFloat
    private let trailing: Trailing

    init(
        title: String,
        help: SettingsHelp? = nil,
        spacing: CGFloat = 8,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.help = help
        self.spacing = spacing
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            CardSectionLabel(title: title)

            if let help {
                SettingsInfoButton(help: help, side: 16)
            }

            Spacer(minLength: spacing)

            trailing
        }
    }
}

extension CardSectionHeader where Trailing == EmptyView {
    init(title: String, help: SettingsHelp? = nil, spacing: CGFloat = 8) {
        self.init(title: title, help: help, spacing: spacing) { EmptyView() }
    }
}

extension Color {
    /// Page background behind cards.
    static var screenBackground: Color { LAMColor.background }
}
import SwiftUI

/// Card shell with a header and an optional footnote. Metrics and benchmark
/// screens share it; only padding and inner spacing vary.
struct InfoCard<Content: View>: View {
    let title: String
    let icon: String?
    let subtitle: String?
    let footer: String?
    let padding: CGFloat
    let headerSpacing: CGFloat
    let contentSpacing: CGFloat?
    private let content: Content

    init(
        title: String,
        icon: String? = nil,
        subtitle: String? = nil,
        footer: String? = nil,
        padding: CGFloat = 16,
        headerSpacing: CGFloat = 14,
        contentSpacing: CGFloat? = 12,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.footer = footer
        self.padding = padding
        self.headerSpacing = headerSpacing
        self.contentSpacing = contentSpacing
        self.content = content()
    }

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: headerSpacing) {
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
import SwiftUI

/// Fill plus hairline border in any shape. The fill sits behind the content,
/// the border on top of it, so a clipped child cannot cover the edge.
struct LAMSurfaceModifier<SurfaceShape: InsettableShape, Fill: ShapeStyle>: ViewModifier {
    let shape: SurfaceShape
    let fill: Fill
    var border: Color? = LAMColor.border
    var borderWidth: CGFloat = 0.75

    func body(content: Content) -> some View {
        content
            .background { shape.fill(fill) }
            .overlay {
                if let border {
                    shape.strokeBorder(border, lineWidth: borderWidth)
                }
            }
    }
}

extension View {
    /// A filled shape behind the view with an optional hairline on top.
    func lamSurface<S: InsettableShape, F: ShapeStyle>(
        _ shape: S,
        fill: F,
        border: Color? = LAMColor.border,
        borderWidth: CGFloat = 0.75
    ) -> some View {
        modifier(
            LAMSurfaceModifier(
                shape: shape,
                fill: fill,
                border: border,
                borderWidth: borderWidth
            )
        )
    }

    /// Muted rounded panel used inside cards for secondary information.
    func lamPanel(
        cornerRadius: CGFloat = 10,
        fill: Color = LAMColor.surfaceMuted,
        border: Color? = LAMColor.border,
        borderWidth: CGFloat = 0.75
    ) -> some View {
        lamSurface(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            fill: fill,
            border: border,
            borderWidth: borderWidth
        )
    }
}
