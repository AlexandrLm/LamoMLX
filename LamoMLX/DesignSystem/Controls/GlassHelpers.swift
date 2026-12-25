import SwiftUI

// MARK: - Liquid Glass helpers

// The app targets iOS/macOS 27, so Liquid Glass is always available and these
// helpers only bundle the brand's glass configuration; no material fallbacks.

extension View {
    /// Brand Liquid Glass surface: regular glass, optionally tinted and
    /// interactive.
    func floatingGlass<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        glassEffect(
            Glass.regular.tint(tint).interactive(interactive),
            in: shape
        )
    }

    /// Glass that appears and disappears by flowing out of a neighbouring
    /// glass inside a `GlassEffectContainer` (the droplet effect).
    func glassMorph(_ id: String, in namespace: Namespace.ID) -> some View {
        glassEffectID(id, in: namespace)
            .glassEffectTransition(.matchedGeometry)
    }
}

extension View {
    /// A moving highlight for labels that are actively working.
    ///
    /// The modifier is always attached and only its mask changes, so toggling
    /// `active` keeps the label's identity and any state or transition inside
    /// it instead of rebuilding the view.
    func shimmering(active: Bool) -> some View {
        modifier(ShimmerModifier(active: active))
    }
}

private struct ShimmerModifier: ViewModifier {
    let active: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.mask {
            if active, !reduceMotion {
                // 30 fps is enough for a slow highlight; 60–120 Hz only burns
                // energy without a visible difference.
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    let time = context.date.timeIntervalSinceReferenceDate
                    let phase = (time.truncatingRemainder(dividingBy: 1.6) / 1.6) * 2.0 - 0.5

                    LinearGradient(
                        colors: [.black.opacity(0.4), .black, .black.opacity(0.4)],
                        startPoint: UnitPoint(x: phase - 0.35, y: 0.5),
                        endPoint: UnitPoint(x: phase + 0.35, y: 0.5)
                    )
                }
            } else {
                Color.black
            }
        }
    }
}
