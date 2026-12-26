import SwiftUI

// MARK: - System

/// Where the device's memory goes, then the limits and states that explain a
/// slow or refused answer. The card above charts the memory of the app over
/// time; this one shows the split right now.
struct MetricsSystemCard: View {
    let sample: MetricsSample
    let context: ContextUsage
    let variant: ModelVariant
    let settings: GenerationSettings

    var body: some View {
        InfoCard(
            title: String(localized: "Устройство"),
            icon: "cpu",
            subtitle: sample.physicalMemory > 0
                ? String(localized: "из \(MetricsFormatter.bytes(sample.physicalMemory))")
                : nil
        ) {
            if let split = memorySplit {
                memoryComposition(split)
                LAMDivider()
            }

            LazyVGrid(
                columns: [
                    GridItem(.adaptive(minimum: 200), spacing: 24, alignment: .leading)
                ],
                alignment: .leading,
                spacing: 8
            ) {
                // The system keeps the memory of its model to itself.
                if !variant.isSystem {
                    MetricRow(
                        label: String(localized: "KV-кэш"),
                        value: String(
                            localized: "≈ \(MetricsFormatter.bytes(kvBytes(context.used))) из \(MetricsFormatter.bytes(kvBytes(context.limit)))"
                        )
                    )
                }
                if let available = sample.availableMemory {
                    MetricRow(
                        label: String(localized: "Доступно приложению"),
                        value: MetricsFormatter.bytes(available),
                        valueTint: availableTint(available)
                    )
                }
                if !variant.isSystem {
                    MetricRow(
                        label: String(localized: "Кэш MLX"),
                        value: MetricsFormatter.bytes(sample.mlxCache)
                    )
                    MetricRow(
                        label: String(localized: "Лимит MLX"),
                        value: MetricsFormatter.bytes(sample.mlxLimit)
                    )
                }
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

    /// The memory of the chat itself: what the model keeps of every token.
    private func kvBytes(_ tokens: Int) -> Int {
        let tokens = min(tokens, context.limit)
        return variant.usesKVCompression(settings)
            ? variant.geometry.compressedKVCacheBytes(contextTokens: tokens)
            : variant.geometry.kvCacheBytes(contextTokens: tokens)
    }

    // MARK: - Memory split

    private struct MemorySplit {
        let app: Int
        let other: Int
        let free: Int
        let total: Int
    }

    /// App, everything else and free pages. "Other" is what remains, so the
    /// three always add up to the physical total even when the kernel counts
    /// inactive pages as neither free nor ours.
    private var memorySplit: MemorySplit? {
        let total = sample.physicalMemory
        guard total > 0, let app = sample.footprint, let free = sample.freeMemory else {
            return nil
        }
        let clampedApp = min(max(app, 0), total)
        let clampedFree = min(max(free, 0), total - clampedApp)
        return MemorySplit(
            app: clampedApp,
            other: total - clampedApp - clampedFree,
            free: clampedFree,
            total: total
        )
    }

    private func memoryComposition(_ split: MemorySplit) -> some View {
        let total = Double(split.total)

        return VStack(alignment: .leading, spacing: 6) {
            LAMDotMeter(
                segments: [
                    LAMDotMeter.Segment(
                        fraction: Double(split.app) / total,
                        color: LAMColor.accent
                    ),
                    LAMDotMeter.Segment(
                        fraction: Double(split.other) / total,
                        color: LAMColor.textSecondary.opacity(0.7)
                    ),
                ],
                dotDiameter: 3.4,
                dotSpacing: 3,
                label: String(localized: "Память устройства")
            )

            LAMFlow(spacing: 8) { legends(split) }
                .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func legends(_ split: MemorySplit) -> some View {
        legend(String(localized: "Приложение"), split.app, LAMColor.accent)
        legend(String(localized: "Другие"), split.other, LAMColor.textSecondary.opacity(0.7))
        legend(String(localized: "Свободно"), split.free, LAMColor.borderStrong)
    }

    private func legend(_ title: String, _ bytes: Int, _ color: Color) -> some View {
        MetricsLegend(title: title, value: MetricsFormatter.bytes(bytes), color: color)
    }

    // MARK: - Tints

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
