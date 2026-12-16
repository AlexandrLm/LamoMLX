import SwiftUI

// MARK: - System

/// Where the device's memory goes, then the limits and states that explain a
/// slow or refused answer. Process memory over time lives in the resources
/// card above; this card shows the split right now.
struct MetricsSystemCard: View {
    let sample: MetricsSample

    var body: some View {
        InfoCard(
            title: String(localized: "Система"),
            icon: "cpu",
            subtitle: sample.physicalMemory > 0
                ? String(localized: "из \(MetricsFormatter.bytes(sample.physicalMemory))")
                : nil,
            padding: MetricsLayout.cardPadding,
            headerSpacing: MetricsLayout.cardHeaderSpacing,
            contentSpacing: MetricsLayout.cardContentSpacing
        ) {
            if let split = memorySplit {
                memoryComposition(split)
                LAMDivider()
            }

            LazyVGrid(
                columns: [
                    GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .leading)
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
                    label: String(localized: "Кэш MLX"),
                    value: MetricsFormatter.bytes(sample.mlxCache)
                )
                MetricRow(
                    label: String(localized: "Лимит MLX"),
                    value: MetricsFormatter.bytes(sample.mlxLimit)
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

            // One line when it fits, a column on narrow phones and large
            // text — never a truncated "Приложен…".
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { legends(split) }
                VStack(alignment: .leading, spacing: 3) { legends(split) }
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func legends(_ split: MemorySplit) -> some View {
        legend(String(localized: "Приложение"), split.app, LAMColor.accent)
        legend(String(localized: "Другие"), split.other, LAMColor.textSecondary.opacity(0.7))
        legend(String(localized: "Свободно"), split.free, LAMColor.border)
    }

    private func legend(_ title: String, _ bytes: Int, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)

            Text(title)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textTertiary)

            Text(MetricsFormatter.bytes(bytes))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(LAMColor.textSecondary)
                .monospacedDigit()
        }
        .lineLimit(1)
        .fixedSize()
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
