import SwiftUI

// MARK: - Header

struct MetricsHeaderCard: View {
    let variantTitle: String
    let layers: Int
    let bits: Int
    let weightsBytes: Int
    let phase: ModelPhaseStyle
    let stats: ConversationStats
    let thermalState: ProcessInfo.ThermalState
    let lowPowerMode: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LAMAdaptiveStack(alignment: .firstTextBaseline) {
                titleBlock
                Spacer(minLength: 8)
                ModelPhasePill(style: phase)
            }
            warnings
            contextBlock
        }
        .lamCard()
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(variantTitle)
                .font(LAMFont.heading)
                .foregroundStyle(LAMColor.textPrimary)

            Text(
                String(
                    localized:
                        "\(MetricsFormatter.layers(layers)) · \(bits) бит · \(ByteSizeFormatter.file(weightsBytes)) весов"
                )
            )
            .font(LAMFont.caption)
            .foregroundStyle(LAMColor.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Thermal and power-saving states only earn a row when they can explain
    /// a slower answer; nominal readings stay in the system card.
    @ViewBuilder
    private var warnings: some View {
        if isHot || lowPowerMode {
            HStack(spacing: 6) {
                if isHot {
                    chip(
                        MetricsFormatter.thermal(thermalState),
                        icon: "thermometer.medium",
                        tint: thermalState == .critical
                            ? LAMColor.danger : LAMColor.warning
                    )
                }
                if lowPowerMode {
                    chip(
                        String(localized: "Экономия"),
                        icon: "bolt.slash",
                        tint: LAMColor.warning
                    )
                }
            }
        }
    }

    private var isHot: Bool {
        thermalState == .serious || thermalState == .critical
    }

    /// The one big figure of the screen: how full the memory of the chat is.
    private var contextBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            LAMAdaptiveStack(alignment: .bottom) {
                contextPercent

                Spacer(minLength: 8)

                VStack(
                    alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2
                ) {
                    HStack(spacing: 4) {
                        if stats.pressure == .critical {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(LAMColor.danger)
                                .accessibilityLabel(String(localized: "Почти заполнен"))
                        }
                        Text(String(localized: "Контекст"))
                            .foregroundStyle(LAMColor.textPrimary)
                    }
                    .font(LAMFont.label)

                    Text(
                        "\(LAMFormat.decimal(stats.estimatedContextTokens)) / \(LAMFormat.decimal(stats.contextLimit))"
                    )
                    .font(LAMFont.caption)
                    .foregroundStyle(LAMColor.textSecondary)
                    .monospacedDigit()
                }
            }

            MetricsContextMeter(segments: compositionSegments)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { legends }
                VStack(alignment: .leading, spacing: 4) { legends }
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var legends: some View {
        legend(
            String(localized: "Промпт"), tokens: stats.promptTokens, color: tint.opacity(0.35))
        legend(String(localized: "Вы"), tokens: stats.userTokens, color: tint.opacity(0.62))
        legend(String(localized: "Ответ"), tokens: stats.assistantTokens, color: tint)
        legend(
            String(localized: "Свободно"), tokens: stats.remainingContextTokens,
            color: LAMColor.borderStrong)
    }

    private var tint: Color {
        stats.pressure.tint
    }

    /// The brand dot face carries the full context percentage, including the
    /// percent sign.
    private var contextPercent: some View {
        let percent = String(Int((stats.contextFraction * 100).rounded()))
        let color: Color = stats.pressure == .critical
            ? LAMColor.danger : LAMColor.textPrimary

        return DotMatrixText(
            text: "\(percent)%",
            dotSize: 3.4,
            spacing: 1.4,
            color: color
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text(
                stats.contextFraction,
                format: .percent.precision(.fractionLength(0))
            )
        )
    }

    private var compositionSegments: [LAMDotMeter.Segment] {
        let limit = Double(max(stats.contextLimit, 1))

        return [
            LAMDotMeter.Segment(
                fraction: Double(stats.promptTokens) / limit,
                color: tint.opacity(0.35)
            ),
            LAMDotMeter.Segment(
                fraction: Double(stats.userTokens) / limit,
                color: tint.opacity(0.62)
            ),
            LAMDotMeter.Segment(
                fraction: Double(stats.assistantTokens) / limit,
                color: tint
            ),
        ]
    }

    private func legend(_ title: String, tokens: Int, color: Color) -> some View {
        MetricsLegend(title: title, value: LAMFormat.decimal(tokens), color: color)
    }

    private func chip(
        _ title: String,
        icon: String,
        tint: Color
    ) -> some View {
        LAMBadge(
            text: title,
            tint: tint,
            leading: .icon(icon),
            size: .regular
        )
    }
}
