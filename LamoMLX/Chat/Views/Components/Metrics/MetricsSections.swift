import MLX
import SwiftUI

/// Shared spacing and widths for the metrics sheet.
enum MetricsLayout {
    static let cardSpacing: CGFloat = 12
    static let contentWidth: CGFloat = 720
    static let tileMinimumWidth: CGFloat = 150
    static let tileMaximumWidth: CGFloat = 320
    static let heroCornerRadius: CGFloat = 20
}

extension MetricsFormatter.Pressure {
    var tint: Color {
        switch self {
        case .normal: LAMColor.accent
        case .elevated: LAMColor.warning
        case .critical: LAMColor.danger
        }
    }
}

// MARK: - Context meter

/// Context gauge in the brand's dot vocabulary: one dot per slice of the
/// window, split into prompt, question and answer layers.
struct MetricsContextMeter: View {
    let segments: [LAMDotMeter.Segment]

    var body: some View {
        LAMDotMeter(
            segments: segments,
            dotDiameter: 4,
            dotSpacing: 3.2,
            label: String(localized: "Контекст")
        )
        .accessibilityHidden(true)
    }
}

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
            VStack(alignment: .leading, spacing: 12) {
                eyebrow
                titleBlock
                warnings
                LAMDivider()
                contextBlock
            }
            .padding(16)
        }
    }

    private var eyebrow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                LAMSignalDot(diameter: 5, pulses: phase.isActive)

                Text(String(localized: "В реальном времени"))
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            ModelPhasePill(style: phase)
                .layoutPriority(1)
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(variantTitle)
                .font(.system(.title3, weight: .semibold))
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)

            Text(
                "\(MetricsFormatter.layers(layers)) · "
                    + "\(MetricsFormatter.bytes(weightsBytes)) \(String(localized: "весов"))"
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
        VStack(alignment: .leading, spacing: 8) {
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

                Text(
                    stats.contextFraction,
                    format: .percent.precision(.fractionLength(0))
                )
                .font(.system(.title3, design: .monospaced, weight: .semibold))
                .foregroundStyle(
                    stats.pressure == .critical ? LAMColor.danger : LAMColor.textPrimary
                )
                .monospacedDigit()
                .contentTransition(.numericText())

                Text(
                    "\(stats.estimatedContextTokens.formatted()) / \(stats.contextLimit.formatted())"
                )
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }

            MetricsContextMeter(segments: compositionSegments)

            HStack(spacing: 12) {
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
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(.caption2, weight: .medium))
            Text(title)
                .font(.system(.caption2, design: .monospaced))
        }
        .foregroundStyle(tint)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - Vitals

/// Four numbers users check most often, in one strip instead of three tall
/// tiles and a separate energy card.
struct MetricsVitalsCard: View {
    let memory: Memory.Snapshot?
    let stats: ConversationStats
    let turnEnergy: TurnEnergy?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        MetricsCard(
            title: String(localized: "Ресурсы"),
            icon: "gauge.with.dots.needle.50percent",
            subtitle: String(localized: "на устройстве")
        ) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                MetricTile(
                    title: String(localized: "Память MLX"),
                    value: MetricsFormatter.bytes(memory?.activeMemory),
                    icon: "memorychip",
                    detail: memoryDetail,
                    progress: memory.map {
                        MetricsFormatter.share($0.activeMemory, of: Memory.memoryLimit)
                    }
                )

                MetricTile(
                    title: String(localized: "Скорость"),
                    value: MetricsFormatter.speed(stats.lastAnswerSpeed),
                    icon: "speedometer",
                    unit: stats.lastAnswerSpeed == nil ? nil : String(localized: "ток/с"),
                    detail: stats.lastAnswerSpeed == nil
                        ? String(localized: "пока нет данных")
                        : String(localized: "последний ответ"),
                    trend: stats.recentSpeeds
                )

                MetricTile(
                    title: String(localized: "KV-кэш"),
                    value: "≈ \(MetricsFormatter.bytes(stats.estimatedKVCacheBytes))",
                    icon: "internaldrive",
                    detail: "\(String(localized: "до")) "
                        + MetricsFormatter.bytes(stats.maxKVCacheBytes)
                )

                MetricTile(
                    title: String(localized: "Энергия"),
                    value: MetricsFormatter.energy(turnEnergy?.joules),
                    icon: "bolt.fill",
                    detail: energyDetail
                )
            }
        }
    }

    /// Four tiles fit across a wide sheet; accessibility text sizes and
    /// phones get two columns so the values keep their breathing room.
    private var columns: [GridItem] {
        [
            GridItem(
                .adaptive(
                    minimum: dynamicTypeSize.isAccessibilitySize
                        ? 230 : MetricsLayout.tileMinimumWidth,
                    maximum: MetricsLayout.tileMaximumWidth
                ),
                spacing: 10,
                alignment: .leading
            )
        ]
    }

    private var memoryDetail: String {
        guard let memory else {
            return String(localized: "модель не загружена")
        }
        return "\(String(localized: "пик")) \(MetricsFormatter.bytes(memory.peakMemory))"
    }

    private var energyDetail: String {
        guard turnEnergy?.joules != nil else {
            return String(localized: "пока нет данных")
        }
        #if os(iOS)
            if turnEnergy?.batteryDeltaPoints != nil {
                return "\(String(localized: "Батарея")) "
                    + MetricsFormatter.batteryDelta(turnEnergy?.batteryDeltaPoints)
            }
        #endif
        return String(localized: "последний ответ")
    }
}

// MARK: - Memory

/// The memory numbers users actually need: free RAM, the process total, the
/// active MLX allocation (model + KV) and MLX's reusable cache.
struct MetricsSystemCard: View {
    let sample: MetricsSample

    var body: some View {
        MetricsCard(
            title: String(localized: "Оперативная память"),
            icon: "memorychip"
        ) {
            MetricRow(
                label: String(localized: "Свободно"),
                value: MetricsFormatter.bytes(sample.freeMemory)
            )
            MetricRow(
                label: String(localized: "Всего"),
                value: MetricsFormatter.bytes(sample.physicalMemory)
            )
            MetricRow(
                label: String(localized: "Процесс"),
                value: MetricsFormatter.bytes(sample.footprint)
            )
            MetricRow(
                label: String(localized: "Модель + KV"),
                value: MetricsFormatter.bytes(sample.memory?.activeMemory)
            )
            MetricRow(
                label: String(localized: "Кэш"),
                value: MetricsFormatter.bytes(sample.memory?.cacheMemory)
            )
        }
    }
}

// MARK: - Conversation

struct MetricsConversationCard: View {
    let stats: ConversationStats

    var body: some View {
        MetricsCard(
            title: String(localized: "Диалог"),
            icon: "bubble.left.and.bubble.right"
        ) {
            HStack(alignment: .top, spacing: 10) {
                cell(String(localized: "Сообщений"), stats.messageCount)
                separator
                cell(String(localized: "Символов"), stats.characterCount)
                separator
                cell(String(localized: "Токенов ≈"), stats.estimatedContextTokens)
                separator
                cell(String(localized: "Сгенерировано"), stats.generatedTokens)
            }
            .padding(.vertical, 1)

            LAMDivider()
                .padding(.vertical, 2)

            if let tokens = stats.lastAnswerTokens, tokens > 0 {
                MetricRow(
                    label: stats.lastAnswerTokensAreExact
                        ? String(localized: "Последний ответ")
                        : String(localized: "Последний ответ ≈"),
                    value: tokens.formatted()
                )
            }

            MetricRow(
                label: String(localized: "Системный промпт"),
                value: stats.promptCharacterCount > 0
                    ? String(localized: "\(stats.promptCharacterCount) символов")
                    : String(localized: "не задан")
            )

            if stats.lastStopReason == .length {
                Label(
                    String(localized: "Ответ оборван по лимиту токенов"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.warning)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func cell(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(value.formatted())
                .font(.system(.title3, design: .monospaced, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var separator: some View {
        Rectangle()
            .fill(LAMColor.border)
            .frame(width: 0.75, height: 26)
            .padding(.top, 2)
            .accessibilityHidden(true)
    }
}
