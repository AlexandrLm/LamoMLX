import MLX
import SwiftUI

// MARK: - System

/// Memory, thermal state and power mode in one compact grid. Active MLX
/// allocation stays in the resource tile above, so this card shows the limit
/// and reusable cache instead of repeating it.
struct MetricsSystemCard: View {
    let sample: MetricsSample

    var body: some View {
        InfoCard(
            title: String(localized: "Система"),
            icon: "cpu",
            padding: MetricsLayout.cardPadding,
            headerSpacing: MetricsLayout.cardHeaderSpacing,
            contentSpacing: MetricsLayout.cardContentSpacing
        ) {
            LazyVGrid(
                columns: [
                    GridItem(
                        .adaptive(minimum: 130),
                        spacing: 14,
                        alignment: .leading
                    ),
                ],
                alignment: .leading,
                spacing: 6
            ) {
                if let available = sample.availableMemory {
                    MetricRow(
                        label: String(localized: "Доступно приложению"),
                        value: MetricsFormatter.bytes(available),
                        valueTint: availableTint(available)
                    )
                }
                MetricRow(
                    label: String(localized: "Свободно в системе"),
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
                    label: String(localized: "Кэш MLX"),
                    value: MetricsFormatter.bytes(sample.memory?.cacheMemory)
                )
                MetricRow(
                    label: String(localized: "Лимит MLX"),
                    value: MetricsFormatter.bytes(Memory.memoryLimit)
                )
                MetricRow(
                    label: String(localized: "Нагрев"),
                    value: MetricsFormatter.thermal(sample.thermalState),
                    valueTint: thermalTint
                )
                MetricRow(
                    label: String(localized: "Энергосбережение"),
                    value: sample.lowPowerMode
                        ? String(localized: "Вкл")
                        : String(localized: "Выкл"),
                    valueTint: sample.lowPowerMode
                        ? LAMColor.warning : LAMColor.textPrimary
                )
            }
        }
    }

    private func availableTint(_ available: Int) -> Color {
        if available < GenerationMemoryBudget.minimumSendBytes {
            return LAMColor.danger
        }
        if available < GenerationMemoryBudget.runtimeReserveBytes {
            return LAMColor.warning
        }
        return LAMColor.textPrimary
    }

    private var thermalTint: Color {
        switch sample.thermalState {
        case .critical:
            LAMColor.danger
        case .fair, .serious:
            LAMColor.warning
        case .nominal:
            LAMColor.textPrimary
        @unknown default:
            LAMColor.textPrimary
        }
    }
}
