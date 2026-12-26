import SwiftUI

/// The one big number of a card, in the dots of the brand. Dots do not grow
/// with the text, so the largest sizes get ordinary type.
struct MetricsDotFigure: View {
    let text: String
    var color: Color = LAMColor.textPrimary

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            Text(text)
                .font(LAMFont.largeTitle)
                .foregroundStyle(color)
                .monospacedDigit()
        } else {
            DotMatrixText(text: text, dotSize: 4.2, spacing: 1.6, color: color)
        }
    }
}

/// The name of a metric. The icon is grey and turns to the colour of the alert
/// together with a second sign, so the colour is never the only signal.
struct MetricTitle: View {
    let title: String
    let icon: String
    var alertIcon: String?
    var tint: Color = LAMColor.accent

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(LAMColor.textTertiary)

            Text(title)
                .foregroundStyle(LAMColor.textSecondary)

            if let alertIcon {
                Image(systemName: alertIcon)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
        }
        .font(LAMFont.label)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

struct MetricValue: View {
    let value: String
    var unit: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(LAMFont.title)
                .foregroundStyle(LAMColor.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())

            if let unit {
                Text(unit)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textSecondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .lamAnimation(LAMMotion.fade, value: value)
    }
}
