import SwiftUI

/// Single-value gauge built from `LAMDotMeter`.
struct LAMProgressBar: View {
    let value: Double
    var tint: Color = LAMColor.accent
    var label: String?

    var body: some View {
        let fraction = min(max(value.isFinite ? value : 0, 0), 1)

        LAMDotMeter(value: fraction, tint: tint, label: label)
    }
}
