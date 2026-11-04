import MLX
import SwiftUI

/// Shared spacing and widths for the metrics sheet.
enum MetricsLayout {
    static let cardSpacing: CGFloat = 12
    static let contentWidth: CGFloat = 720
    static let tileMinimumWidth: CGFloat = 150
    static let tileMaximumWidth: CGFloat = 320
    static let iconTileSide: CGFloat = 44
}

/// Phase label and colors in one place instead of three separate switches.
struct MetricsPhaseStyle {
    let label: String
    let fill: Color
    let text: Color
    let dot: Color

    init(phase: ChatModel.Phase, isGenerating: Bool) {
        switch phase {
        case .idle:
            label = String(localized: "Не загружена")
            fill = LAMColor.surfaceMuted
            text = LAMColor.textSecondary
            dot = LAMColor.textTertiary
        case .downloading(let progress):
            label = "\(String(localized: "Скачивание")) \(Int(progress * 100))%"
            fill = LAMColor.surfaceMuted
            text = LAMColor.textSecondary
            dot = LAMColor.textTertiary
        case .loading:
            label = String(localized: "Загрузка")
            fill = LAMColor.surfaceMuted
            text = LAMColor.textSecondary
            dot = LAMColor.textTertiary
        case .failed:
            label = String(localized: "Ошибка")
            fill = LAMColor.danger.opacity(0.12)
            text = LAMColor.danger
            dot = LAMColor.danger
        case .ready:
            label = isGenerating
                ? String(localized: "Отвечает")
                : String(localized: "Готова")
            fill = LAMColor.signal
            text = LAMColor.onSignal
            dot = LAMColor.onSignal
        }
    }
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

// MARK: - Header

struct MetricsHeaderCard: View {
    let variantTitle: String
    let layers: Int
    let weightsBytes: Int
    let phase: MetricsPhaseStyle
    let contextLimit: Int
    let thermalState: ProcessInfo.ThermalState
    let lowPowerMode: Bool

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 12) {
                    LAMIconTile(systemName: "cpu", side: MetricsLayout.iconTileSide)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(variantTitle)
                            .font(.system(.subheadline, weight: .medium))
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

                    Spacer(minLength: 8)

                    phasePill
                        .layoutPriority(1)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { chips }
                    VStack(alignment: .leading, spacing: 6) { chips }
                }
            }
            .padding(16)
        }
    }

    private var phasePill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(phase.dot)
                .frame(width: 4, height: 4)

            Text(phase.label)
                .font(.system(.caption2, design: .monospaced, weight: .medium))
                .tracking(0.8)
                .textCase(.uppercase)
                .lineLimit(1)
        }
        .foregroundStyle(phase.text)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(phase.fill, in: Capsule())
        .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
    }

    @ViewBuilder
    private var chips: some View {
        chip(
            String(localized: "Контекст \(contextLimit / 1024)K"),
            icon: "text.alignleft"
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

    var body: some View {
        let speed = MetricsFormatter.speed(stats.lastAnswerSpeed)
        let contextText = contextDetail

        MetricsCard(
            title: String(localized: "Сейчас"),
            icon: "gauge.with.dots.needle.50percent"
        ) {
            LazyVGrid(
                columns: [
                    GridItem(
                        .adaptive(
                            minimum: MetricsLayout.tileMinimumWidth,
                            maximum: MetricsLayout.tileMaximumWidth
                        ),
                        spacing: 18,
                        alignment: .leading
                    )
                ],
                alignment: .leading,
                spacing: 18
            ) {
                MetricTile(
                    title: String(localized: "Память MLX"),
                    value: MetricsFormatter.bytes(memory?.activeMemory),
                    icon: "memorychip",
                    detail: memory.map {
                        "\(String(localized: "пик")) \(MetricsFormatter.bytes($0.peakMemory))"
                    } ?? String(localized: "модель не загружена")
                )

                MetricTile(
                    title: String(localized: "Контекст"),
                    value: stats.estimatedContextTokens.formatted(),
                    icon: "text.alignleft",
                    detail: contextText,
                    tint: stats.pressure.tint,
                    progress: stats.contextFraction,
                    valueAccessoryIcon: stats.pressure == .critical
                        ? "exclamationmark.triangle.fill"
                        : nil,
                    accessibilityValueText:
                        "\(stats.contextPercent)% \(String(localized: "из")) "
                        + "\(stats.contextLimit.formatted()) \(String(localized: "токенов"))"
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

    private var contextDetail: String {
        let base =
            "\(String(localized: "из")) \(stats.contextLimit.formatted()) · "
            + "\(stats.contextPercent)%"
        guard stats.pressure == .critical else { return base }
        return base + " · " + String(localized: "почти заполнен")
    }
}

// MARK: - Memory

struct MetricsMemoryCard: View {
    let sample: MetricsSample

    var body: some View {
        MetricsCard(title: String(localized: "Память"), icon: "memorychip") {
            if let memory = sample.memory {
                MetricRow(
                    label: String(localized: "Пул MLX"),
                    value: "\(MetricsFormatter.bytes(memory.cacheMemory)) / "
                        + "\(MetricsFormatter.bytes(Memory.cacheLimit))"
                )
                MetricRow(
                    label: String(localized: "Пик MLX"),
                    value: MetricsFormatter.bytes(memory.peakMemory)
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

// MARK: - Energy

struct MetricsEnergyCard: View {
    let sample: MetricsSample
    let turnEnergy: TurnEnergy?
    let lastTurnUsedTools: Bool

    var body: some View {
        MetricsCard(title: String(localized: "Энергия"), icon: "bolt.fill") {
            MetricRow(
                label: String(localized: "За последний ответ"),
                value: MetricsFormatter.energy(turnEnergy?.joules)
            )
            MetricRow(
                label: String(localized: "С запуска"),
                value: MetricsFormatter.energy(
                    sample.energy.processEnergyNanojoules.map { Double($0) / 1_000_000_000 }
                )
            )

            #if os(iOS)
                MetricRow(
                    label: String(localized: "Батарея"),
                    value: MetricsFormatter.batteryLevel(sample.energy.batteryLevel)
                )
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

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(LAMColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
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
