import SwiftUI

/// Compact live dashboard preview shown in the model picker: the current
/// phase, context pressure, decode speed and process memory on one card.
/// Tapping it opens the full metrics sheet, so the picker keeps its quiet
/// layout while metrics stay one glance away.
struct MetricsSummaryCard: View {
    let phase: ModelPhaseStyle
    let stats: ConversationStats
    let sample: MetricsSample
    let liveSpeed: Double?
    let isGenerating: Bool
    let onTap: () -> Void

    private static let valueHeight: CGFloat = 20
    private static let detailHeight: CGFloat = 15

    var body: some View {
        CardSurface {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 10) {
                    header
                    LAMDivider()
                    HStack(alignment: .top, spacing: 12) {
                        contextCell
                        speedCell
                        memoryCell
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(
                LAMPressableStyle(highlight: LAMColor.textPrimary.opacity(0.05))
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityHint(String(localized: "Открыть экран показателей"))
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LAMColor.textSecondary)
                .frame(width: 15)

            Text(String(localized: "Показатели"))
                .font(.system(.subheadline, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 8)

            ModelPhasePill(style: phase)

            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(LAMColor.textTertiary)
        }
    }

    // MARK: - Cells

    private var contextCell: some View {
        VStack(alignment: .leading, spacing: 3) {
            cellLabel(String(localized: "Контекст"))

            HStack(spacing: 4) {
                DotMatrixText(
                    text: "\(contextPercent)%",
                    dotSize: 1.1,
                    spacing: 1.1,
                    color: contextPercentColor
                )

                if stats.pressure == .critical {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(LAMColor.danger)
                }
            }
            .frame(minHeight: Self.valueHeight, alignment: .leading)

            LAMDotMeter(
                value: stats.contextFraction,
                tint: stats.pressure.tint,
                dotDiameter: 3,
                dotSpacing: 2.6
            )
            .frame(minHeight: Self.detailHeight, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var speedCell: some View {
        let value = speedValue

        return VStack(alignment: .leading, spacing: 3) {
            cellLabel(String(localized: "Скорость"))

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(MetricsFormatter.speed(value))
                    .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .monospacedDigit()
                    .contentTransition(.numericText())

                if value != nil {
                    Text(String(localized: "ток/с"))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(LAMColor.textTertiary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minHeight: Self.valueHeight, alignment: .leading)

            Text(speedDetail)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minHeight: Self.detailHeight, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var memoryCell: some View {
        VStack(alignment: .leading, spacing: 3) {
            cellLabel(String(localized: "Память"))

            Text(MetricsFormatter.bytes(sample.footprint))
                .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                .foregroundStyle(LAMColor.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minHeight: Self.valueHeight, alignment: .leading)

            Text(String(localized: "процесс"))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
                .frame(minHeight: Self.detailHeight, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cellLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(LAMColor.textTertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    // MARK: - Values

    private var contextPercent: Int {
        Int((stats.contextFraction * 100).rounded())
    }

    private var contextPercentColor: Color {
        stats.pressure == .critical ? LAMColor.danger : LAMColor.textPrimary
    }

    private var speedValue: Double? {
        (isGenerating ? liveSpeed : nil) ?? stats.lastAnswerSpeed
    }

    private var speedDetail: String {
        if isGenerating, liveSpeed == nil {
            return String(localized: "готовит ответ…")
        }
        if isGenerating {
            return String(localized: "сейчас")
        }
        if let average = stats.averageSpeed {
            return String(localized: "средняя \(MetricsFormatter.speed(average))")
        }
        return String(localized: "пока нет данных")
    }

    private var accessibilityLabelText: String {
        let speed = speedValue.map {
            "\(MetricsFormatter.speed($0)) \(String(localized: "ток/с"))"
        } ?? "—"
        return "\(String(localized: "Показатели")). \(String(localized: "Контекст")) \(contextPercent)%, \(String(localized: "Скорость")) \(speed), \(String(localized: "Память")) \(MetricsFormatter.bytes(sample.footprint)). \(phase.label)"
    }
}

#if DEBUG
    #Preview("Сводка показателей") {
        MetricsSummaryCard(
            phase: ModelPhaseStyle(phase: .ready, isGenerating: false),
            stats: ConversationStats(
                messages: [
                    ChatMessage(role: .user, text: "Сколько памяти занимает модель?"),
                    ChatMessage(
                        role: .assistant,
                        text: "Около гигабайта, и ответ идёт быстро.",
                        tokensPerSecond: 38.4,
                        generatedTokens: 96
                    ),
                ],
                systemPrompt: "You are a helpful assistant.",
                contextLimit: 8192
            ),
            sample: MetricsSample(
                mlxActive: 1_200_000_000,
                mlxPeak: 1_300_000_000,
                mlxCache: 40_000_000,
                mlxLimit: 6_000_000_000,
                footprint: 1_500_000_000,
                freeMemory: 3_000_000_000,
                availableMemory: 2_500_000_000,
                physicalMemory: 8_000_000_000,
                thermalState: .nominal,
                lowPowerMode: false
            ),
            liveSpeed: nil,
            isGenerating: false,
            onTap: {}
        )
        .padding(16)
        .background(LAMColor.background)
    }
#endif
