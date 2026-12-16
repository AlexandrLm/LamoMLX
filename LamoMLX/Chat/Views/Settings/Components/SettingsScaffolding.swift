import SwiftUI

/// Scrollable canvas shared by every settings detail screen: same width,
/// insets and background as the index.
struct SettingsScreen<Content: View>: View {
    let title: String
    private let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 28)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.screenBackground.ignoresSafeArea())
        .navigationTitle(title)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .navigationChromeBackground()
        #endif
    }
}
import SwiftUI

/// Label, help button and reset affordance shared by slider and stepper rows.
/// The caller supplies the value control as the trailing content.
struct SettingsRowHeader<Trailing: View>: View {
    let title: String
    var icon: String?
    var help: SettingsHelp?
    var isDefault = true
    var onReset: (() -> Void)?
    var spacing: CGFloat = 8
    private let trailing: Trailing

    init(
        title: String,
        icon: String? = nil,
        help: SettingsHelp? = nil,
        isDefault: Bool = true,
        onReset: (() -> Void)? = nil,
        spacing: CGFloat = 8,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.icon = icon
        self.help = help
        self.isDefault = isDefault
        self.onReset = onReset
        self.spacing = spacing
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
                    .frame(width: 16)
            }

            Text(title)
                .font(.system(.footnote, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)

            if let help {
                SettingsInfoButton(help: help, side: 16)
            }

            Spacer(minLength: 8)

            if !isDefault, let onReset {
                LAMIconButton(
                    label: String(localized: "Вернуть значение по умолчанию"),
                    action: onReset
                ) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(LAMColor.textTertiary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
            }

            trailing
        }
    }
}
import SwiftUI

/// Optional trailing status pill for `SettingsMenuRow`.
struct SettingsMenuBadge {
    let text: String
    var isActive = false
}

/// One entry in the settings index or inside a card. `tile` is the full-bleed
/// index row with an icon plate; `inline` is a lighter row that aligns with
/// the card header and sits next to dividers or pickers.
struct SettingsMenuRow: View {
    enum Style {
        case tile
        case inline
    }

    let icon: String
    let title: String
    let subtitle: String
    var badge: SettingsMenuBadge?
    var style: Style = .tile

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Group {
            switch style {
            case .tile: tileBody
            case .inline: inlineBody
            }
        }
        .opacity(isEnabled ? 1 : 0.48)
    }

    private var tileBody: some View {
        HStack(spacing: 10) {
            LAMIconTile(systemName: icon, side: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.subheadline, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(subtitle)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 8)

            if let badge {
                rowBadge(badge)
            }

            chevron
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var inlineBody: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)

                Text(subtitle)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 8)

            if let badge {
                rowBadge(badge)
            }

            chevron
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func rowBadge(_ badge: SettingsMenuBadge) -> some View {
        LAMBadge(
            text: badge.text,
            tint: badge.isActive ? LAMColor.textPrimary : LAMColor.textTertiary,
            fill: badge.isActive ? .tinted(LAMColor.accent) : .solid(LAMColor.surfaceMuted),
            borderTint: badge.isActive ? LAMColor.accent.opacity(0.30) : LAMColor.border,
            leading: badge.isActive ? .dot(LAMColor.accent) : .none,
            size: .compact
        )
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(LAMColor.textTertiary)
            .frame(width: 24, height: 24)
            .background(LAMColor.surfaceMuted, in: Circle())
    }
}

/// Title on the left and a menu picker on the right, aligned with the inline
/// menu row so a card reads as one list.
struct SettingsPickerRow<Value: Hashable, Options: View>: View {
    let title: String
    let icon: String
    @Binding var selection: Value
    private let options: Options

    init(
        title: String,
        icon: String,
        selection: Binding<Value>,
        @ViewBuilder options: () -> Options
    ) {
        self.title = title
        self.icon = icon
        _selection = selection
        self.options = options()
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 18)

            Text(title)
                .font(.system(.footnote, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)

            Spacer(minLength: 8)

            Picker(title, selection: $selection) {
                options
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .font(LAMFont.body(13))
        }
        .padding(.vertical, 6)
    }
}
import SwiftUI

/// Short explanation attached to a control. The question-mark button keeps
/// long copy out of the layout and reveals it on demand, which lets dense
/// screens stay compact without losing the reasoning behind a setting.
struct SettingsHelp {
    let title: String
    let text: String
}

/// The small `?` affordance used next to settings labels. It opens the same
/// content as a popover on both platforms and stays out of the tab order's
/// way visually: a quiet circle, not a second button.
struct SettingsInfoButton: View {
    let help: SettingsHelp
    var side: CGFloat = 18

    @State private var showsHelp = false

    var body: some View {
        Button {
            showsHelp.toggle()
        } label: {
            Image(systemName: "questionmark")
                .font(.system(size: side * 0.48, weight: .bold, design: .rounded))
                .foregroundStyle(LAMColor.textTertiary)
                .frame(width: side, height: side)
                .background(Circle().fill(LAMColor.surfaceMuted))
                .overlay(Circle().strokeBorder(LAMColor.border, lineWidth: 0.75))
                .contentShape(Circle())
                .iconHitTarget()
        }
        .buttonStyle(.plain)
        .help(help.title)
        .accessibilityLabel(String(localized: "Пояснение к настройке"))
        .accessibilityHint(help.title)
        .popover(isPresented: $showsHelp, arrowEdge: .bottom) {
            popover
        }
    }

    private var popover: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(help.title)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(LAMColor.textPrimary)

            Text(help.text)
                .font(.system(.footnote))
                .foregroundStyle(LAMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 280, alignment: .leading)
        #if os(iOS)
            .presentationCompactAdaptation(.popover)
        #endif
    }
}

/// A toggle with its label on the left and an optional explanation button.
/// The switch stays on the trailing edge, so several rows line up as a column.
struct SettingsToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var help: SettingsHelp?
    var isEnabled = true

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(LAMFont.body(14))
                .foregroundStyle(LAMColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if let help {
                SettingsInfoButton(help: help, side: 16)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .tint(LAMColor.accent)
                .accessibilityLabel(title)
        }
        .opacity(isEnabled ? 1 : 0.45)
        .disabled(!isEnabled)
    }
}
