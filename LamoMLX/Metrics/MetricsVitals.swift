import SwiftUI

// MARK: - Vitals

/// The numbers users watch most: memory and speed with their live charts,
/// then KV cache and energy, each on a card of its own.
struct MetricsVitals: View {
    let sample: MetricsSample
    let timeline: MetricsTimeline
    let stats: ConversationStats
    let liveSpeed: Double?
    let isGenerating: Bool
    let turnEnergy: TurnEnergy?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: LAMSpace.cards) {
            LazyVGrid(
                columns: columns(minimum: MetricsLayout.chartMinimumWidth), spacing: LAMSpace.cards
            ) {
                memoryPanel
                speedPanel
            }

            LazyVGrid(columns: tileColumns, spacing: LAMSpace.cards) {
                MetricTile(
                    title: String(localized: "KV-кэш"),
                    value: "≈ \(MetricsFormatter.bytes(stats.estimatedKVCacheBytes))",
                    icon: "internaldrive",
                    detail: String(
                        localized: "до \(MetricsFormatter.bytes(stats.maxKVCacheBytes))"
                    ),
                    progress: MetricsFormatter.share(
                        stats.estimatedKVCacheBytes,
                        of: stats.maxKVCacheBytes
                    )
                )

                if let energyDetail {
                    MetricTile(
                        title: String(localized: "Энергия"),
                        value: MetricsFormatter.energy(turnEnergy?.joules),
                        icon: "bolt",
                        detail: energyDetail
                    )
                }
            }
        }
    }

    /// Two panels side by side on a wide sheet, stacked on a phone and at
    /// accessibility text sizes so values keep their room.
    private func columns(minimum: CGFloat) -> [GridItem] {
        [
            GridItem(
                .adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 260 : minimum),
                spacing: LAMSpace.cards,
                alignment: .top
            ),
        ]
    }

    /// As many columns as tiles, so they share the row instead of leaving an
    /// empty slot.
    private var tileColumns: [GridItem] {
        let column = GridItem(.flexible(), spacing: LAMSpace.cards, alignment: .top)
        return dynamicTypeSize.isAccessibilitySize || energyDetail == nil
            ? [column] : [column, column]
    }

    // MARK: - Memory

    private var memoryPanel: some View {
        MetricsChartPanel(
            title: String(localized: "Память"),
            icon: "memorychip",
            value: MetricsFormatter.bytes(sample.footprint),
            unit: String(localized: "процесс"),
            caption: String(localized: "90 с"),
            detail: memoryDetail,
            tint: memoryTint,
            alertIcon: memoryIsTight ? "exclamationmark.triangle.fill" : nil,
            showsChart: timeline.latestTime != nil
        ) {
            MetricsDotChart(source: .timeline(timeline), tint: memoryTint)
        }
    }

    private var memoryDetail: String {
        let peak = MetricsFormatter.bytes(timeline.peakMemory)
        guard let active = sample.mlxActive else {
            return String(localized: "пик \(peak)")
        }
        return String(localized: "MLX \(MetricsFormatter.bytes(active)) · пик \(peak)")
    }

    /// Tight when MLX nears its limit or, on iOS, when the OS is about to
    /// refuse new allocations; the same thresholds the send guard uses.
    private var memoryIsTight: Bool {
        if let usage = sample.mlxUsage, usage >= 0.85 { return true }
        if let available = sample.availableMemory,
            available < GenerationMemoryBudget.runtimeReserveBytes
        {
            return true
        }
        return false
    }

    private var memoryTint: Color {
        if let usage = sample.mlxUsage, usage >= 0.95 { return LAMColor.danger }
        if let available = sample.availableMemory,
            available < GenerationMemoryBudget.minimumSendBytes
        {
            return LAMColor.danger
        }
        return memoryIsTight ? LAMColor.warning : LAMColor.accent
    }

    // MARK: - Speed

    private var speedPanel: some View {
        let live = isGenerating ? liveSpeed : nil
        var values = stats.recentSpeeds
        if let live { values.append(live) }

        return MetricsChartPanel(
            title: String(localized: "Скорость"),
            icon: "speedometer",
            value: live.map { "≈ \(MetricsFormatter.speed($0))" }
                ?? MetricsFormatter.speed(stats.lastAnswerSpeed),
            unit: (live ?? stats.lastAnswerSpeed) == nil ? nil : String(localized: "ток/с"),
            caption: String(localized: "по ответам"),
            detail: speedDetail(live: live),
            showsChart: !values.isEmpty
        ) {
            MetricsDotChart(
                source: .series(values),
                lastIsLive: live != nil,
                reference: stats.averageSpeed
            )
        }
    }

    private func speedDetail(live: Double?) -> String {
        if isGenerating, live == nil {
            return String(localized: "готовит ответ…")
        }
        guard let average = stats.averageSpeed else {
            return live == nil
                ? String(localized: "Появится после первого ответа")
                : String(localized: "сейчас")
        }
        let averageText = String(localized: "средняя \(MetricsFormatter.speed(average))")
        return live == nil ? averageText : "\(String(localized: "сейчас")) · \(averageText)"
    }

    // MARK: - Energy

    /// Nil without a reading: some devices have no energy counter.
    private var energyDetail: String? {
        guard let turnEnergy else { return nil }
        #if os(iOS)
            if turnEnergy.batteryDeltaPoints != nil {
                return String(
                    localized:
                        "Батарея \(MetricsFormatter.batteryDelta(turnEnergy.batteryDeltaPoints))"
                )
            }
        #endif
        return turnEnergy.joules != nil ? String(localized: "последний ответ") : nil
    }
}
