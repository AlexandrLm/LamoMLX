import MLX
import SwiftUI

/// Shared spacing and widths for the metrics sheet.
enum MetricsLayout {
    static let cardSpacing: CGFloat = 14
    static let contentWidth: CGFloat = 720
    static let tileMinimumWidth: CGFloat = 168
    static let tileMaximumWidth: CGFloat = 340
    static let heroCornerRadius: CGFloat = 20
    static let contextSegments = 32
}

extension MetricsFormatter.Pressure {
    var tint: Color {
        switch self {
        case .normal: LAMColor.signal
        case .elevated: LAMColor.warning
        case .critical: LAMColor.danger
        }
    }
}

// MARK: - Context meter

/// A segmented gauge instead of a continuous bar: it reads like a technical
/// instrument and stays legible when the value changes quickly.
struct MetricsContextMeter: View {
    let fraction: Double
    let tint: Color
    private let segments = MetricsLayout.contextSegments

    var body: some View {
        let clamped = min(max(fraction, 0), 1)
        let lit = Int((clamped * Double(segments)).rounded())

        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { index in
                Capsule()
                    .fill(index < lit ? tint : LAMColor.border)
                    .frame(maxWidth: .infinity)
                    .frame(height: 6)
            }
        }
        .animation(.easeOut(duration: 0.35), value: lit)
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
            VStack(alignment: .leading, spacing: 16) {
                eyebrow
                titleBlock
                chipsRow
                LAMDivider()
                contextMeter
            }
            .padding(18)
        }
    }

    private var eyebrow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                LAMSignalDot(diameter: 5, pulses: phase.isActive)

                Text("В реальном времени")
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
        VStack(alignment: .leading, spacing: 4) {
            Text(variantTitle)
                .font(.system(.title2, weight: .semibold))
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
            .textCase(.uppercase)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var chipsRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(alignment: .leading, spacing: 6) { chips }
        }
    }

    @ViewBuilder
    private var chips: some View {
        chip(
            String(localized: "Окно \(stats.contextLimit / 1024)K"),
            icon: "rectangle.stack"
        )
        chip(
            MetricsFormatter.thermal(thermalState),
            icon: "thermometer.medium",
            tint: thermalTint
        )
        if lowPowerMode {
            chip(String(localized: "Экономия"), icon: "bolt.slash")
        }
    }

    private var contextMeter: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "text.alignleft")
                        .font(.system(.caption2, weight: .medium))

                    Text("Контекст")
                        .font(.system(.caption2, design: .monospaced, weight: .medium))
                        .tracking(0.6)
                        .textCase(.uppercase)
                }
                .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                Text("\(stats.contextPercent)%")
                    .font(.system(.title2, design: .monospaced, weight: .semibold))
                    .foregroundStyle(LAMColor.textPrimary)
                    .monospacedDigit()
                    .contentTransition(.numericText())

                Text("\(stats.estimatedContextTokens.formatted()) / \(stats.contextLimit.formatted())")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LAMColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            MetricsContextMeter(
                fraction: stats.contextFraction,
                tint: stats.pressure.tint
            )

            HStack(spacing: 5) {
                if stats.pressure == .critical {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("Почти заполнен")
                } else {
                    Text("Оценка по истории диалога")
                }
            }
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(
                stats.pressure == .critical ? LAMColor.danger : LAMColor.textTertiary
            )
        }
        .accessibilityElement(children: .combine)
    }

    private var thermalTint: Color {
        switch thermalState {
        case .serious: LAMColor.warning
        case .critical: LAMColor.danger
        default: LAMColor.textSecondary
        }
    }

    private func chip(
        _ title: String,
        icon: String,
        tint: Color = LAMColor.textSecondary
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
        .padding(.vertical, 5)
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - Summary

struct MetricsSummaryCard: View {
    let memory: Memory.Snapshot?
    let stats: ConversationStats

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let speed = MetricsFormatter.speed(stats.lastAnswerSpeed)

        MetricsCard(
            title: String(localized: "Ресурсы"),
            icon: "gauge.with.dots.needle.50percent",
            subtitle: String(localized: "на устройстве")
        ) {
            LazyVGrid(
                columns: [
                    GridItem(
                        .adaptive(
                            minimum: tileMinimumWidth,
                            maximum: MetricsLayout.tileMaximumWidth
                        ),
                        spacing: 14,
                        alignment: .leading
                    )
                ],
                alignment: .leading,
                spacing: 14
            ) {
                MetricTile(
                    title: String(localized: "Память MLX"),
                    value: MetricsFormatter.bytes(memory?.activeMemory),
                    icon: "memorychip",
                    detail: memory.map {
                        "\(String(localized: "пик")) \(MetricsFormatter.bytes($0.peakMemory))"
                    } ?? String(localized: "модель не загружена"),
                    progress: memory.map {
                        MetricsFormatter.share($0.activeMemory, of: Memory.memoryLimit)
                    }
                )

                MetricTile(
                    title: String(localized: "Скорость"),
                    value: speed,
                    icon: "speedometer",
                    unit: stats.lastAnswerSpeed == nil ? nil : String(localized: "ток/с"),
                    detail: stats.lastAnswerSpeed == nil
                        ? String(localized: "пока нет данных")
                        : String(localized: "последний ответ")
                )

                MetricTile(
                    title: String(localized: "KV-кэш"),
                    value: "≈ \(MetricsFormatter.bytes(stats.estimatedKVCacheBytes))",
                    icon: "internaldrive",
                    detail: "\(String(localized: "до")) "
                        + "\(MetricsFormatter.bytes(stats.maxKVCacheBytes))"
                )
            }
        }
    }

    /// Three tiles fit on a wide sheet; accessibility text sizes get two
    /// columns so the numbers and their captions keep their breathing room.
    private var tileMinimumWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 230 : MetricsLayout.tileMinimumWidth
    }
}

// MARK: - Memory

struct MetricsMemoryCard: View {
    let sample: MetricsSample

    var body: some View {
        MetricsCard(
            title: String(localized: "Память"),
            icon: "memorychip",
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

            LAMDivider()
                .padding(.vertical, 2)

            MetricRow(
                label: String(localized: "Процесс"),
                value: MetricsFormatter.bytes(sample.footprint)
            )
            MetricRow(
                label: String(localized: "RAM всего"),
                value: MetricsFormatter.bytes(sample.physicalMemory)
            )
        }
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

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Пул MLX")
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

            GeometryReader { proxy in
                let width = proxy.size.width

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LAMColor.surfaceMuted)

                    Capsule()
                        .fill(LAMColor.signal)
                        .frame(width: width * activeFraction)

                    Capsule()
                        .fill(LAMColor.signal.opacity(0.38))
                        .frame(width: width * cacheFraction)
                        .offset(x: width * activeFraction)
                }
                .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                .clipShape(Capsule())
            }
            .frame(height: 10)
            .animation(
                .easeOut(duration: 0.4),
                value: activeFraction + cacheFraction
            )

            HStack(spacing: 14) {
                legend(title: "Активные", value: active, color: LAMColor.signal)
                legend(
                    title: "Кэш",
                    value: cache,
                    color: LAMColor.signal.opacity(0.38)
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

// MARK: - Energy

struct MetricsEnergyCard: View {
    let sample: MetricsSample
    let turnEnergy: TurnEnergy?
    let lastTurnUsedTools: Bool

    var body: some View {
        MetricsCard(
            title: String(localized: "Энергия"),
            icon: "bolt.fill",
            subtitle: "Darwin"
        ) {
            turnEnergyHighlight

            LAMDivider()
                .padding(.vertical, 2)

            MetricRow(
                label: String(localized: "С запуска"),
                value: MetricsFormatter.energy(
                    sample.energy.processEnergyNanojoules.map { Double($0) / 1_000_000_000 }
                )
            )

            #if os(iOS)
                batteryRow
                MetricRow(
                    label: String(localized: "Батарея за ответ"),
                    value: MetricsFormatter.batteryDelta(turnEnergy?.batteryDeltaPoints)
                )
            #endif

            if lastTurnUsedTools {
                note(String(localized: "Включает время сетевых инструментов и ожидание страниц."))
            }

            if sample.lowPowerMode {
                Label(
                    String(localized: "Экономия энергии включена — скорость может быть ниже."),
                    systemImage: "bolt.slash"
                )
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.warning)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var turnEnergyHighlight: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("За последний ответ")
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .tracking(0.6)
                    .textCase(.uppercase)
                    .foregroundStyle(LAMColor.textTertiary)

                Text(MetricsFormatter.energy(turnEnergy?.joules))
                    .font(.system(.title2, design: .monospaced, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }

            Spacer(minLength: 8)

            Image(systemName: "bolt.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LAMColor.onSignal)
                .frame(width: 36, height: 36)
                .background(LAMColor.signal, in: Circle())
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    #if os(iOS)
        private var batteryRow: some View {
            HStack(spacing: 8) {
                Text("Батарея")
                    .font(.system(.footnote))
                    .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                MetricsBatteryGlyph(level: sample.energy.batteryLevel)

                Text(MetricsFormatter.batteryLevel(sample.energy.batteryLevel))
                    .font(.system(.footnote, design: .monospaced, weight: .medium))
                    .foregroundStyle(LAMColor.textPrimary)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        }
    #endif

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MetricsBatteryGlyph: View {
    let level: Double?

    var body: some View {
        let fraction = min(max(level ?? 0, 0), 1)
        let tint: Color = {
            guard level != nil else { return LAMColor.textTertiary }
            if fraction <= 0.2 { return LAMColor.danger }
            if fraction <= 0.35 { return LAMColor.warning }
            return LAMColor.signal
        }()

        HStack(spacing: 1.5) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(LAMColor.borderStrong, lineWidth: 1)

                    if fraction > 0 {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(tint)
                            .frame(
                                width: max(1, (proxy.size.width - 4) * fraction),
                                height: max(1, proxy.size.height - 4)
                            )
                            .offset(x: 2, y: 2)
                    }
                }
            }
            .frame(width: 28, height: 14)

            Capsule()
                .fill(LAMColor.borderStrong)
                .frame(width: 1.5, height: 5)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Conversation

struct MetricsConversationCard: View {
    let stats: ConversationStats

    var body: some View {
        let hasGeneration = stats.lastAnswerTokens != nil || stats.generatedTokens > 0

        MetricsCard(
            title: String(localized: "Диалог"),
            icon: "bubble.left.and.bubble.right"
        ) {
            MetricRow(
                label: String(localized: "Сообщений"),
                value: stats.messageCount.formatted()
            )
            MetricRow(
                label: String(localized: "Символов"),
                value: stats.characterCount.formatted()
            )
            MetricRow(
                label: String(localized: "Токенов ≈"),
                value: stats.estimatedContextTokens.formatted()
            )

            if hasGeneration {
                LAMDivider()
                    .padding(.vertical, 2)
            }

            if let tokens = stats.lastAnswerTokens, tokens > 0 {
                MetricRow(
                    label: stats.lastAnswerTokensAreExact
                        ? String(localized: "Последний ответ")
                        : String(localized: "Последний ответ ≈"),
                    value: tokens.formatted()
                )
            }

            if stats.generatedTokens > 0 {
                MetricRow(
                    label: String(localized: "Сгенерировано"),
                    value: stats.generatedTokens.formatted()
                )
            }

            MetricRow(
                label: String(localized: "Системный промпт"),
                value: stats.promptCharacterCount > 0
                    ? MetricsFormatter.symbols(stats.promptCharacterCount)
                    : String(localized: "не задан")
            )
        }
    }
}
