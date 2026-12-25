import SwiftUI

/// Prompt shown above a set of separate HTML/CSS/JS fences. The whole card is
/// one tap target; code blocks below remain readable and copyable.
struct MiniAppLaunchCard: View {
    let bundle: MiniAppBundle
    let action: () -> Void

    @State private var isHovered = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LAMRadius.control, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "play.fill")
                    .font(LAMFont.icon(.regular, .bold))
                    .foregroundStyle(LAMColor.onSignal)
                    .frame(width: 32, height: 32)
                    .background(
                        LAMColor.signal,
                        in: RoundedRectangle(cornerRadius: LAMRadius.chip, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Мини-приложение"))
                        .font(LAMFont.rowTitle)
                        .foregroundStyle(LAMColor.textPrimary)

                    if !bundle.summary.isEmpty {
                        Text(verbatim: bundle.summary)
                            .font(LAMFont.caption)
                            .foregroundStyle(LAMColor.textTertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                LAMDisclosureIndicator()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lamSurface(
                shape,
                fill: LAMColor.surface,
                border: isHovered ? LAMColor.accent.opacity(0.45) : LAMColor.border
            )
            .contentShape(shape)
        }
        .buttonStyle(.lamCard)
        .onHover { isHovered = $0 }
        .accessibilityLabel(String(localized: "Запустить мини-приложение"))
        .accessibilityValue(bundle.summary)
    }
}
