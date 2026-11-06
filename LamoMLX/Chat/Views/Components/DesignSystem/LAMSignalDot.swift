import SwiftUI

/// The single green presence light. It pops in first, then (optionally)
/// breathes. The pulse is a repeating animation, so SwiftUI does not
/// re-evaluate the body every frame.
struct LAMSignalDot: View {
    var diameter: CGFloat = 6
    var pulses = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var bright = false

    var body: some View {
        let phase = (pulses && !reduceMotion) ? (bright ? 1.0 : 0.0) : 1.0

        Circle()
            .fill(LAMColor.accent)
            .frame(width: diameter, height: diameter)
            .opacity(shown ? 0.45 + 0.55 * phase : 0)
            .scaleEffect(shown ? 0.82 + 0.18 * phase : 0.01)
            .animation(
                reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.55),
                value: shown
            )
            .task(id: pulses) {
                shown = true
                if pulses, !reduceMotion {
                    bright = false
                    withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) {
                        bright = true
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.25)) { bright = true }
                }
            }
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}
