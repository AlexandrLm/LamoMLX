import MLX
import SwiftUI

// MARK: - Header

struct MetricsHeaderCard: View {
    let variantTitle: String
    let layers: Int
    let weightsBytes: Int
    let phase: ModelPhaseStyle
    let stats: ConversationStats
    let thermalState: ProcessInfo.ThermalState
    let lowPowerMode: Bool

    var body: some View {
        CardSurface(cornerRadius: MetricsLayout.heroCornerRadius) {
            VStack(alignment: .leading, spacing: 8) {
                eyebrow
                titleBlock
                warnings
                LAMDivider()
                contextBlock
            }
            .padding(MetricsLayout.cardPadding)
        }
    }

    private var eyebrow: some View {
        CardEyebrow(label: String(localized: "В реальном времени")) {
            LAMSignalDot(diameter: 5, pulses: phase.isActive)
        } trailing: {
            ModelPhasePill(style: phase)
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(variantTitle)
                .font(.system(.headline, weight: .semibold))
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)

            Text(
                String(
                    localized:
                        "\(MetricsFormatter.layers(layers)) · \(MetricsFormatter.bytes(weightsBytes)) весов"
                )
            )
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(LAMColor.textTertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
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

    private var contextBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "text.alignleft")
                        .font(.system(.caption2, weight: .medium))

                    Text(String(localized: "Контекст"))
                        .font(.system(.caption2, design: .monospaced, weight: .medium))
                        .tracking(0.6)
                        .textCase(.uppercase)
                }
                .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                if stats.pressure == .critical {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(.caption2, weight: .semibold))
                        .foregroundStyle(LAMColor.danger)
                        .accessibilityLabel(String(localized: "Почти заполнен"))
                }

                contextPercent

                Text(
                    "\(stats.estimatedContextTokens.formatted()) / \(stats.contextLimit.formatted())"
                )
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }

            MetricsContextMeter(segments: compositionSegments)

            HStack(spacing: 10) {
                legend(
                    String(localized: "Промпт"),
                    tokens: stats.promptTokens,
                    color: tint.opacity(0.35)
                )
                legend(
                    String(localized: "Вы"),
                    tokens: stats.userTokens,
                    color: tint.opacity(0.62)
                )
                legend(
                    String(localized: "Ответ"),
                    tokens: stats.assistantTokens,
                    color: tint
                )
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var tint: Color {
        stats.pressure.tint
    }

    /// The brand dot face carries the context percentage digits; the units
    /// stay in monospaced type because the face has no `%` glyph.
    private var contextPercent: some View {
        let digits = String(Int((stats.contextFraction * 100).rounded()))
        let color: Color = stats.pressure == .critical
            ? LAMColor.danger : LAMColor.textPrimary

        return HStack(alignment: .firstTextBaseline, spacing: 2) {
            DotMatrixText(
                text: digits,
                dotSize: 1.3,
                spacing: 1.3,
                color: color
            )
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }

            Text(verbatim: "%")
                .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                .foregroundStyle(color)
        }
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
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)

            Text(title)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)

            Text(tokens.formatted())
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .minimumScaleFactor(0.7)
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
            uppercase: false,
            tracking: 0
        )
    }
}
