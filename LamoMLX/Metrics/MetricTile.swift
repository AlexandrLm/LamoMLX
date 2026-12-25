import SwiftUI

/// A single prominent number with a short explanation, on a card of its own.
struct MetricTile: View {
    let title: String
    let value: String
    let icon: String
    var unit: String?
    var detail: String?
    var tint: Color = LAMColor.accent
    var progress: Double?
    /// A non-color signal for a critical value, such as a warning triangle.
    var valueAccessoryIcon: String?
    /// Spoken value for the combined accessibility element.
    var accessibilityValueText: String?

    var body: some View {
        tile
            .accessibilityElement(children: .combine)
            .modifier(TileAccessibilityValue(text: accessibilityValueText))
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 6) {
            MetricTitle(title: title, icon: icon, alertIcon: valueAccessoryIcon, tint: tint)

            MetricValue(value: value, unit: unit)

            if let progress {
                LAMProgressBar(
                    value: min(max(progress, 0), 1),
                    tint: tint
                )
            }

            if let detail {
                Text(detail)
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .lamCard()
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

private struct TileAccessibilityValue: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text {
            content.accessibilityValue(Text(text))
        } else {
            content
        }
    }
}
