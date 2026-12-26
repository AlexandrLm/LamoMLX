import SwiftUI

/// A coloured dot, what it stands for and how much of it there is.
struct MetricsLegend: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)

            Text(title)
                .foregroundStyle(LAMColor.textSecondary)

            Text(value)
                .foregroundStyle(LAMColor.textPrimary)
                .monospacedDigit()
        }
        .font(LAMFont.caption)
    }
}
