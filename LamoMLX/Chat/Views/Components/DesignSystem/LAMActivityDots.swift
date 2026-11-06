import SwiftUI

// MARK: - Activity

/// A five-dot wave used while the model is thinking or loading. It replaces
/// the system spinner so activity is expressed in the brand's own vocabulary.
struct LAMActivityDots: View {
    var dotCount = 5
    var diameter: CGFloat = 3.5
    var spacing: CGFloat = 3
    var active = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(
            .animation(minimumInterval: 1 / 30, paused: !active || reduceMotion)
        ) { context in
            let time = context.date.timeIntervalSinceReferenceDate

            HStack(spacing: spacing) {
                ForEach(0..<dotCount, id: \.self) { index in
                    let wave = active && !reduceMotion
                        ? max(0, sin(time * 3.4 - Double(index) * 0.6))
                        : 0
                    Circle()
                        .fill(active ? LAMColor.accent : LAMColor.textTertiary)
                        .frame(width: diameter, height: diameter)
                        .opacity(0.28 + 0.72 * wave)
                        .scaleEffect(0.82 + 0.28 * wave)
                }
            }
        }
        .frame(height: diameter + 1)
        .accessibilityElement()
        .accessibilityLabel(active ? String(localized: "Модель работает") : String(localized: "Ожидание"))
    }
}
