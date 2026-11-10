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
        VStack(alignment: .leading, spacing: 6) {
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
        .padding(.vertical, 1)
    }

    private var stepper: some View {
        HStack(spacing: 0) {
            StepButton(
                symbol: "minus",
                enabled: value > range.lowerBound
            ) {
                value = max(range.lowerBound, value - step)
            }

            Text(valueText)
                .font(.system(.caption, design: .monospaced, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .frame(minWidth: 54)

            StepButton(
                symbol: "plus",
                enabled: value < range.upperBound
            ) {
                value = min(range.upperBound, value + step)
            }
        }
        .background(LAMColor.surfaceMuted, in: Capsule())
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
        .fixedSize()
    }

}
import SwiftUI

/// Small plus/minus control used by the generation steppers.
struct StepButton: View {
    let symbol: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(enabled ? LAMColor.textPrimary : LAMColor.textTertiary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
                .iconHitTarget()
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(
            symbol == "minus"
                ? String(localized: "Уменьшить") : String(localized: "Увеличить")
        )
    }
}
