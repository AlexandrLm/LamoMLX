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
