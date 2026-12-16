import SwiftUI

struct MetricRow: View {
    let label: String
    let value: String
    var valueTint: Color = LAMColor.textPrimary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(.caption))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)

            Spacer(minLength: 0)

            Text(value)
                .font(.system(.caption, design: .monospaced, weight: .medium))
                .foregroundStyle(valueTint)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
