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
                Button(action: onReset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(LAMColor.textTertiary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "Вернуть значение по умолчанию"))
                .accessibilityLabel(String(localized: "Вернуть значение по умолчанию"))
            }

            trailing
        }
    }
}
