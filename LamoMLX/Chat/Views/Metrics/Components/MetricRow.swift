import SwiftUI

/// Label on the left, value on the right. The value never wraps — "290.1 МБ"
/// split over two lines reads as two numbers — so the label gives way first.
struct MetricRow: View {
    let label: String
    let value: String
    var valueTint: Color = LAMColor.textPrimary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(.caption))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer(minLength: 0)

            Text(value)
                .font(.system(.caption, design: .monospaced, weight: .medium))
                .foregroundStyle(valueTint)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }
}
