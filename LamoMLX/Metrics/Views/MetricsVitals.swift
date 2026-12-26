import SwiftUI

/// The two readings that change while you look: memory and speed, each with
/// its chart.
struct MetricsVitals: View {
    let sample: MetricsSample
    let timeline: MetricsTimeline
    let stats: ConversationStats
    let liveSpeed: Double?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Side by side on a wide sheet, one under the other on a phone.
        LazyVGrid(
            columns: [
                GridItem(
                    .adaptive(
                        minimum: dynamicTypeSize.isAccessibilitySize
                            ? 260 : MetricsLayout.chartMinimumWidth),
                    spacing: LAMSpace.cards, alignment: .top)
            ],
            spacing: LAMSpace.cards
        ) {
            speedPanel
            memoryPanel
        }
    }

    // MARK: - Speed

    private var speedPanel: some View {
        var values = stats.recentSpeeds
        if let liveSpeed { values.append(liveSpeed) }
        let shown = liveSpeed ?? stats.recentSpeeds.last

        return MetricsChartPanel(
            title: String(localized: "Скорость"),
            icon: "speedometer",
            value: liveSpeed.map { "≈ \(MetricsFormatter.speed($0))" }
                ?? MetricsFormatter.speed(shown),
            unit: shown == nil ? nil : String(localized: "ток/с"),
            caption: String(localized: "по ответам"),
            detail: speedDetail,
            // One answer is a number, not a chart.
            showsChart: values.count > 1
        ) {
            MetricsDotChart(
                source: .series(values), lastIsLive: liveSpeed != nil,
                reference: stats.averageSpeed)
        }
    }

    private var speedDetail: String {
        let average = stats.averageSpeed.map {
            String(localized: "средняя \(MetricsFormatter.speed($0))")
        }
        if liveSpeed != nil {
            return [String(localized: "сейчас"), average].compactMap(\.self)
                .joined(separator: " · ")
        }
        return average ?? String(localized: "Появится после первого ответа")
    }

    // MARK: - Memory

    private var memoryPanel: some View {
        MetricsChartPanel(
            title: String(localized: "Память"),
            icon: "memorychip",
            value: MetricsFormatter.bytes(sample.footprint),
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
}
