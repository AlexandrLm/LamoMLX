import MLX
import SwiftUI

// MARK: - Memory

/// The memory numbers users actually need: free RAM, the process total, the
/// active MLX allocation (model + KV) and MLX's reusable cache. Rows wrap into
/// columns on wide sheets so the card stays short.
struct MetricsSystemCard: View {
    let sample: MetricsSample

    var body: some View {
        InfoCard(
            title: String(localized: "Оперативная память"),
            icon: "memorychip",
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
}
