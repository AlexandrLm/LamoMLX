import SwiftUI

/// Slider with its label and value on one line and the track right under
/// it. Parameters that differ from their default get a small reset button
/// next to the value.
struct SliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var icon: String?
    var hint: String?
    var help: SettingsHelp?
    var isDefault = true
    var onReset: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRowHeader(
                title: title,
                icon: icon,
                help: help,
                isDefault: isDefault,
                onReset: onReset
            ) {
                Text(valueText)
                    .font(.system(.footnote, design: .monospaced, weight: .semibold))
                    .foregroundStyle(isDefault ? LAMColor.textPrimary : LAMColor.accent)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .frame(minWidth: 32, alignment: .trailing)
            }

            Slider(value: $value, in: range, step: step)
                .tint(LAMColor.accent)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)

            if let hint {
                Text(hint)
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
