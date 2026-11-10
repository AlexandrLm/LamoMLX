import SwiftUI

/// Gives a compact icon control the 44 pt minimum hit area required on iOS
/// without changing how the glyph itself is drawn. Layout does grow to the
/// minimum, which is intended: rows already reserve that height.
private struct IconHitTarget: ViewModifier {
    let side: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .frame(minWidth: side, minHeight: side)
                .contentShape(Rectangle())
        #else
            content
        #endif
    }
}

extension View {
    /// Expands a small icon control to the platform's minimum tappable size.
    func iconHitTarget(_ side: CGFloat = 44) -> some View {
        modifier(IconHitTarget(side: side))
    }
}
