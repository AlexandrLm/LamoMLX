import SwiftUI

/// Slider with a labelled value, optional icon and explanation. Parameters
/// that differ from their default get a small reset button next to the value.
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
        VStack(alignment: .leading, spacing: 8) {
            SettingsRowHeader(
                title: title,
                icon: icon,
                help: help,
                isDefault: isDefault,
                onReset: onReset
            ) {
                LAMBadge(
                    text: valueText,
                    tint: LAMColor.textPrimary,
                    fill: .solid(LAMColor.surfaceMuted),
                    uppercase: false,
                    tracking: 0
                )
                .monospacedDigit()
                .contentTransition(.numericText())
            }

            Slider(value: $value, in: range, step: step)
                .tint(LAMColor.accent)

            if let hint {
                Text(hint)
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 1)
    }
}
