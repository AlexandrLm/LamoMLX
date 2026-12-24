import SwiftUI

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

/// The four movements of the interface.
enum LAMMotion {
    /// A control answers a finger or the pointer.
    static let press = Animation.easeOut(duration: 0.12)
    /// Something appears, disappears or changes colour in place.
    static let fade = Animation.easeOut(duration: 0.2)
    /// Something changes its position or size.
    static let move = Animation.snappy(duration: 0.25)
    /// Glass drops split and join in the composer.
    static let morph = Animation.spring(response: 0.45, dampingFraction: 0.72)
}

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

/// `withAnimation` that respects Reduce Motion.
func withLAMAnimation<Result>(
    _ animation: Animation, _ body: () throws -> Result
) rethrows -> Result {
    #if os(iOS)
        let reducesMotion = UIAccessibility.isReduceMotionEnabled
    #elseif os(macOS)
        let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    #else
        let reducesMotion = false
    #endif
    return try withAnimation(reducesMotion ? nil : animation, body)
}
