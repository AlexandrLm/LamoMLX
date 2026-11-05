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
            HStack(alignment: .center, spacing: 8) {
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

                Text(valueText)
                    .font(.system(.caption, design: .monospaced, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LAMColor.surfaceMuted, in: Capsule())
                    .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                    .fixedSize()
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
