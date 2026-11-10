import SwiftUI

// MARK: - Context meter

/// Context gauge in the brand's dot vocabulary: one dot per slice of the
/// window, split into prompt, question and answer layers.
struct MetricsContextMeter: View {
    let segments: [LAMDotMeter.Segment]

    var body: some View {
        LAMDotMeter(
            segments: segments,
            dotDiameter: 4,
            dotSpacing: 3.2,
            label: String(localized: "Контекст")
        )
        .accessibilityHidden(true)
    }
}
