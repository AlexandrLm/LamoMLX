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
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(
            symbol == "minus"
                ? String(localized: "Уменьшить") : String(localized: "Увеличить")
        )
    }
}
