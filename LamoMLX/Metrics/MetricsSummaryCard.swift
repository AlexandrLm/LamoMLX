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

    var body: some View {
        CardSurface {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    LAMAdaptiveStack(alignment: .top) {
                        contextCell
                        speedCell
                        memoryCell
                    }
                }
                .padding(LAMSpace.card)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.lamRow)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityHint(String(localized: "Открыть экран показателей"))
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - Header

    private var header: some View {
        LAMAdaptiveStack(spacing: 8) {
            Text(String(localized: "Показатели"))
                .font(LAMFont.rowTitle)
                .foregroundStyle(LAMColor.textPrimary)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                ModelPhasePill(style: phase)
                LAMDisclosureIndicator()
            }
        }
    }

    // MARK: - Cells

    private var contextCell: some View {
        cell(String(localized: "Контекст")) {
            HStack(spacing: 4) {
                Text(stats.contextFraction, format: .percent.precision(.fractionLength(0)))
                    .foregroundStyle(
                        stats.pressure == .critical ? LAMColor.danger : LAMColor.textPrimary)

                if stats.pressure == .critical {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(LAMFont.icon(.small, .semibold))
                        .foregroundStyle(LAMColor.danger)
                }
            }
        }
    }

    private var speedCell: some View {
        cell(String(localized: "Скорость")) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(MetricsFormatter.speed(speedValue))
                if speedValue != nil {
                    Text(String(localized: "ток/с"))
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textSecondary)
                }
            }
        }
    }

    private var memoryCell: some View {
        cell(String(localized: "Память")) {
            Text(MetricsFormatter.bytes(sample.footprint))
        }
    }

    private func cell(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            value()
                .font(LAMFont.figure)
                .foregroundStyle(LAMColor.textPrimary)
                .contentTransition(.numericText())

            Text(title)
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Values

    private var contextPercent: Int {
        Int((stats.contextFraction * 100).rounded())
    }

    private var speedValue: Double? {
        (isGenerating ? liveSpeed : nil) ?? stats.lastAnswerSpeed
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
