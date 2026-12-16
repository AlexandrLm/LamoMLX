import MLX
import SwiftUI

// MARK: - Vitals

/// Four numbers users check most often, in one strip instead of three tall
/// tiles and a separate energy card.
struct MetricsVitalsCard: View {
    let memory: Memory.Snapshot?
    let stats: ConversationStats
    let turnEnergy: TurnEnergy?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        InfoCard(
            title: String(localized: "Ресурсы"),
            icon: "gauge.with.dots.needle.50percent",
            subtitle: String(localized: "на устройстве"),
            padding: MetricsLayout.cardPadding,
            headerSpacing: MetricsLayout.cardHeaderSpacing,
            contentSpacing: MetricsLayout.cardContentSpacing
        ) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                MetricTile(
                    title: String(localized: "Память MLX"),
                    value: MetricsFormatter.bytes(memory?.activeMemory),
                    icon: "memorychip",
                    detail: memoryDetail,
                    tint: memoryTint,
                    progress: memoryUsage,
                    valueAccessoryIcon: memoryAlertIcon
                )

                MetricTile(
                    title: String(localized: "Скорость"),
                    value: MetricsFormatter.speed(stats.lastAnswerSpeed),
                    icon: "speedometer",
                    unit: stats.lastAnswerSpeed == nil ? nil : String(localized: "ток/с"),
                    detail: speedDetail,
                    trend: stats.recentSpeeds
                )

                MetricTile(
                    title: String(localized: "KV-кэш"),
                    value: "≈ \(MetricsFormatter.bytes(stats.estimatedKVCacheBytes))",
                    icon: "internaldrive",
                    detail: String(
                        localized:
                            "до \(MetricsFormatter.bytes(stats.maxKVCacheBytes))"
                    ),
                    progress: MetricsFormatter.share(
                        stats.estimatedKVCacheBytes,
                        of: stats.maxKVCacheBytes
                    )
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
                spacing: 8,
                alignment: .leading
            ),
        ]
    }

    private var memoryUsage: Double? {
        guard let memory else { return nil }
        return MetricsFormatter.share(
            memory.activeMemory,
            of: Memory.memoryLimit
        )
    }

    private var memoryTint: Color {
        guard let usage = memoryUsage else { return LAMColor.accent }
        if usage >= 0.95 { return LAMColor.danger }
        if usage >= 0.85 { return LAMColor.warning }
        return LAMColor.accent
    }

    private var memoryAlertIcon: String? {
        guard let usage = memoryUsage, usage >= 0.85 else { return nil }
        return "exclamationmark.triangle.fill"
    }

    private var memoryDetail: String {
        guard let memory else {
            return String(localized: "модель не загружена")
        }
        return String(
            localized: "пик \(MetricsFormatter.bytes(memory.peakMemory))"
        )
    }

    private var speedDetail: String {
        guard let average = stats.averageSpeed else {
            return String(localized: "пока нет данных")
        }
        return String(localized: "средняя \(MetricsFormatter.speed(average))")
    }

    private var energyDetail: String {
        guard let turnEnergy else {
            return String(localized: "пока нет данных")
        }
        #if os(iOS)
            if turnEnergy.batteryDeltaPoints != nil {
                return String(
                    localized:
                        "Батарея \(MetricsFormatter.batteryDelta(turnEnergy.batteryDeltaPoints))"
                )
            }
        #endif
        return turnEnergy.joules != nil
            ? String(localized: "последний ответ")
            : String(localized: "пока нет данных")
    }
}
