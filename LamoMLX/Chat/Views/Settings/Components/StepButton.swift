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

/// Capsule chrome shared by the stepper and token field: muted fill with a
/// hairline that strengthens while the field is focused.
struct StepControlCapsule<Content: View>: View {
    var isFocused = false
    var horizontalPadding: CGFloat = 0
    private let content: Content

    init(
        isFocused: Bool = false,
        horizontalPadding: CGFloat = 0,
        @ViewBuilder content: () -> Content
    ) {
        self.isFocused = isFocused
        self.horizontalPadding = horizontalPadding
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 0) {
            content
        }
        .padding(.horizontal, horizontalPadding)
        .background(LAMColor.surfaceMuted, in: Capsule())
        .overlay(
            Capsule().strokeBorder(
                isFocused ? LAMColor.borderStrong : LAMColor.border,
                lineWidth: isFocused ? 1 : 0.75
            )
        )
        .fixedSize()
    }
}
