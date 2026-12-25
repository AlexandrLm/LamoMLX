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
                    .lamCaption()
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            trailing
                .layoutPriority(1)
        }
    }
}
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
                    .strokeBorder(LAMColor.border, lineWidth: LAMStroke.hairline)
            }
    }
}

/// The one card header: icon, title and a caption on the trailing edge.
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
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .font(LAMFont.icon(.regular))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 16)
            }

            Text(title)
                .font(LAMFont.rowTitle)
                .foregroundStyle(LAMColor.textPrimary)

            if let info {
                SettingsInfoButton(help: info)
            }

            Spacer(minLength: 8)

            if let subtitle {
                Text(subtitle)
                    .font(LAMFont.mono)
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
            .lamCaption()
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
                SettingsInfoButton(help: help)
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
/// Card shell with a header and an optional footnote. Screens share it; only
/// padding and inner spacing vary.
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
        padding: CGFloat = LAMSpace.card,
        headerSpacing: CGFloat = 12,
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
                            .font(LAMFont.mono)
                            .foregroundStyle(LAMColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(padding)
        }
    }
}
/// Fill plus hairline border in any shape. The fill sits behind the content,
/// the border on top of it, so a clipped child cannot cover the edge.
struct LAMSurfaceModifier<SurfaceShape: InsettableShape, Fill: ShapeStyle>: ViewModifier {
    let shape: SurfaceShape
    let fill: Fill
    var border: Color? = LAMColor.border
    var borderWidth: CGFloat = LAMStroke.hairline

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
        borderWidth: CGFloat = LAMStroke.hairline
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

    /// A card around one object: a document, a file, an overview.
    func lamCard(padding: CGFloat = LAMSpace.card) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lamSurface(
                RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous),
                fill: LAMColor.surface)
            .contentShape(RoundedRectangle(cornerRadius: LAMRadius.card, style: .continuous))
    }

    /// Muted rounded panel used inside cards for secondary information.
    func lamPanel(
        cornerRadius: CGFloat = LAMRadius.control,
        fill: Color = LAMColor.surfaceMuted,
        border: Color? = LAMColor.border,
        borderWidth: CGFloat = LAMStroke.hairline
    ) -> some View {
        lamSurface(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            fill: fill,
            border: border,
            borderWidth: borderWidth
        )
    }
}
