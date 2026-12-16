import SwiftUI

/// A single prominent number with a short explanation. Lives inside the
/// overview card as a quiet well, so it reads as one panel instead of a card
/// nested in another card.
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: icon)
                    .font(.system(.caption2, weight: .semibold))
                    .foregroundStyle(tint)

                Text(title)
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(0.6)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 2)

                if let valueAccessoryIcon {
                    Image(systemName: valueAccessoryIcon)
                        .font(.system(.caption2, weight: .bold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(.headline, design: .monospaced, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                if let unit {
                    Text(unit)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                }
            }

            if let progress {
                LAMProgressBar(
                    value: min(max(progress, 0), 1),
                    tint: tint
                )
            }

            if let detail {
                Text(detail)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .lamPanel(cornerRadius: 10, border: nil)
        .animation(.easeOut(duration: 0.25), value: value)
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
