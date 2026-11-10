import SwiftUI

/// Applies an animation unless the system asks to reduce motion. Use it for
/// decorative transitions; layout is never animated, so turning motion off
/// cannot change what the user sees, only how it arrives.
private struct LAMAnimationModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let animation: Animation
    let value: Value

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

extension View {
    /// `animation(_:value:)` that respects Reduce Motion.
    func lamAnimation<Value: Equatable>(
        _ animation: Animation,
        value: Value
    ) -> some View {
        modifier(LAMAnimationModifier(animation: animation, value: value))
    }
}
