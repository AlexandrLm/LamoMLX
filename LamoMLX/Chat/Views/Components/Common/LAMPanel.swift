import SwiftUI

/// Muted rounded panel used inside cards for secondary information. It keeps
/// the background and hairline border in one place instead of repeating the
/// same `RoundedRectangle` pair in every row.
struct LAMPanelModifier: ViewModifier {
    var cornerRadius: CGFloat = 10
    var fill: Color = LAMColor.surfaceMuted
    var border: Color? = LAMColor.border
    var borderWidth: CGFloat = 0.75

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill)
            }
            .overlay {
                if let border {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(border, lineWidth: borderWidth)
                }
            }
    }
}

extension View {
    func lamPanel(
        cornerRadius: CGFloat = 10,
        fill: Color = LAMColor.surfaceMuted,
        border: Color? = LAMColor.border,
        borderWidth: CGFloat = 0.75
    ) -> some View {
        modifier(
            LAMPanelModifier(
                cornerRadius: cornerRadius,
                fill: fill,
                border: border,
                borderWidth: borderWidth
            )
        )
    }
}
