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

// MARK: - System

/// Memory and energy detail in one card. On a wide sheet the two groups sit
/// side by side, which keeps the whole screen close to a single viewport.
struct MetricsSystemCard: View {
    let sample: MetricsSample
    let turnEnergy: TurnEnergy?
    let lastTurnUsedTools: Bool

    var body: some View {
        MetricsCard(
            title: String(localized: "Система"),
            icon: "cpu",
            subtitle: String(localized: "MLX + процесс")
        ) {
            if let memory = sample.memory {
                MetricsMemoryBudget(
                    active: memory.activeMemory,
                    cache: memory.cacheMemory,
                    limit: Memory.memoryLimit
                )

                LAMDivider()
                    .padding(.vertical, 2)
            }

            LazyVGrid(
                columns: [
                    GridItem(.adaptive(minimum: 240), spacing: 20, alignment: .leading)
                ],
                alignment: .leading,
                spacing: 14
            ) {
                group(String(localized: "Память")) { memoryRows }
                group(String(localized: "Энергия")) { energyRows }
            }
        }
    }

    @ViewBuilder
    private var memoryRows: some View {
        if let memory = sample.memory {
            MetricRow(
                label: String(localized: "Пик MLX"),
                value: MetricsFormatter.bytes(memory.peakMemory)
            )
            MetricRow(
                label: String(localized: "Кэш-лимит"),
                value: MetricsFormatter.bytes(Memory.cacheLimit)
            )
            MetricRow(
                label: String(localized: "Лимит MLX"),
                value: MetricsFormatter.bytes(Memory.memoryLimit)
            )
        } else {
            MetricRow(
                label: String(localized: "MLX"),
                value: String(localized: "Не загружен")
            )
        }

        MetricRow(
            label: String(localized: "Процесс"),
            value: MetricsFormatter.bytes(sample.footprint)
        )
        MetricRow(
            label: String(localized: "RAM всего"),
            value: MetricsFormatter.bytes(sample.physicalMemory)
        )
    }

    @ViewBuilder
    private var energyRows: some View {
        MetricRow(
            label: String(localized: "С запуска"),
            value: MetricsFormatter.energy(
                sample.energy.processEnergyNanojoules.map { Double($0) / 1_000_000_000 }
            )
        )

        #if os(iOS)
            MetricRow(
                label: String(localized: "Батарея за ответ"),
                value: MetricsFormatter.batteryDelta(turnEnergy?.batteryDeltaPoints)
            )
        #endif

        MetricRow(
            label: String(localized: "Нагрев"),
            value: MetricsFormatter.thermal(sample.thermalState),
            valueTint: thermalTint
        )

        if sample.lowPowerMode {
            MetricRow(
                label: String(localized: "Экономия"),
                value: String(localized: "вкл."),
                valueTint: LAMColor.warning
            )
        }

        if lastTurnUsedTools {
            Text(String(localized: "Включает время сетевых инструментов и ожидание страниц."))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var thermalTint: Color {
        switch sample.thermalState {
        case .serious: LAMColor.warning
        case .critical: LAMColor.danger
        default: LAMColor.textPrimary
        }
    }

    private func group<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardSectionLabel(title: title)

            VStack(spacing: 8) {
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MetricsMemoryBudget: View {
    let active: Int
    let cache: Int
    let limit: Int

    var body: some View {
        let total = max(limit, 1)
        let activeFraction = min(1, max(0, Double(active) / Double(total)))
        let cacheFraction = min(
            1 - activeFraction,
            max(0, Double(cache) / Double(total))
        )

        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(localized: "Пул MLX"))
                    .font(.system(.footnote))
                    .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                Text(
                    "\(MetricsFormatter.bytes(active + cache)) / "
                        + "\(MetricsFormatter.bytes(limit))"
                )
                .font(.system(.footnote, design: .monospaced, weight: .medium))
                .foregroundStyle(LAMColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }

            LAMDotMeter(
                segments: [
                    LAMDotMeter.Segment(
                        fraction: activeFraction,
                        color: LAMColor.accent
                    ),
                    LAMDotMeter.Segment(
                        fraction: cacheFraction,
                        color: LAMColor.accent.opacity(0.38)
                    ),
                ],
                dotDiameter: 4,
                dotSpacing: 3.2
            )
            .animation(
                .easeOut(duration: 0.4),
                value: activeFraction + cacheFraction
            )
            .accessibilityHidden(true)

            HStack(spacing: 14) {
                legend(
                    title: String(localized: "Активные"),
                    value: active,
                    color: LAMColor.accent
                )
                legend(
                    title: String(localized: "Кэш"),
                    value: cache,
                    color: LAMColor.accent.opacity(0.38)
                )
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func legend(title: String, value: Int, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)

            Text(title)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)

            Text(MetricsFormatter.bytes(value))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textSecondary)
                .lineLimit(1)
        }
        .minimumScaleFactor(0.8)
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
