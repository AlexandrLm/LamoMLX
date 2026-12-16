import SwiftUI

/// Integer control with the same visual weight as `SliderRow`: label and hint
/// on one column, a compact minus/value/plus capsule on the other.
struct GenerationStepRow: View {
    let title: String
    let help: SettingsHelp?
    let valueText: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    var icon: String?
    var isDefault = true
    var onReset: (() -> Void)?

    var body: some View {
        SettingsRowHeader(
            title: title,
            icon: icon,
            help: help,
            isDefault: isDefault,
            onReset: onReset,
            spacing: 10
        ) {
            stepper
        }
    }

    private var stepper: some View {
        StepControlCapsule {
            StepButton(
                symbol: "minus",
                enabled: value > range.lowerBound
            ) {
                value = max(range.lowerBound, value - step)
            }

            Text(valueText)
                .font(.system(.caption, design: .monospaced, weight: .medium))
                .foregroundStyle(isDefault ? LAMColor.textPrimary : LAMColor.accent)
                .monospacedDigit()
                .contentTransition(.numericText())
                .frame(minWidth: 40)

            StepButton(
                symbol: "plus",
                enabled: value < range.upperBound
            ) {
                value = min(range.upperBound, value + step)
            }
        }
    }
}
