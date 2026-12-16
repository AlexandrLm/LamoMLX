import SwiftUI

/// How much of the device memory the weights and the KV cache will take.
/// Reads only the draft, so it can be placed on any screen that edits one.
struct GenerationMemoryPanel: View {
    @Binding var draft: GenerationSettings
    let weightsBytes: Int
    let geometry: ModelGeometry
    let physicalMemory: Int

    init(
        draft: Binding<GenerationSettings>,
        weightsBytes: Int,
        geometry: ModelGeometry = .lfm3,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) {
        self._draft = draft
        self.weightsBytes = weightsBytes
        self.geometry = geometry
        self.physicalMemory = max(physicalMemory, 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            meter
            legendRow

            if let memoryWarning {
                Label(memoryWarning, systemImage: "exclamationmark.triangle")
                    .font(LAMFont.mono(9.5))
                    .foregroundStyle(LAMColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Parts

    /// One line: what the weights and KV cache add up to and how much of
    /// the device that is. Tinted once it passes half of physical memory.
    private var header: some View {
        CardSectionHeader(title: String(localized: "Память")) {
            Text(
                "≈ \(ByteSizeFormatter.label(weightsBytes + kvBytes)) · "
                    + String(
                        localized:
                            "\(LAMFormat.percent(usedShare)) из \(ByteSizeFormatter.label(physicalMemory))"
                    )
            )
            .font(.system(.caption2, design: .monospaced, weight: .medium))
            .foregroundStyle(usedShare > 0.5 ? LAMColor.warning : LAMColor.textSecondary)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }

    private var meter: some View {
        LAMDotMeter(
            segments: [
                LAMDotMeter.Segment(
                    fraction: weightsShare,
                    color: LAMColor.accent
                ),
                LAMDotMeter.Segment(
                    fraction: kvShare,
                    color: LAMColor.accent.opacity(0.35)
                ),
            ],
            dotDiameter: 3.4,
            dotSpacing: 3.2
        )
        .accessibilityHidden(true)
    }

    private var legendRow: some View {
        HStack(spacing: 14) {
            legend(
                title: String(localized: "Веса"),
                value: weightsBytes,
                color: LAMColor.accent
            )
            legend(
                title: String(localized: "KV-кэш ≈"),
                value: kvBytes,
                color: LAMColor.accent.opacity(0.35)
            )
        }
        .accessibilityElement(children: .combine)
    }

    private func legend(title: String, value: Int, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)

            Text(title)
                .font(LAMFont.mono(9))
                .foregroundStyle(LAMColor.textTertiary)

            Text(ByteSizeFormatter.label(value))
                .font(LAMFont.mono(9))
                .foregroundStyle(LAMColor.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: - Numbers

    private var kvBytes: Int {
        draft.estimatedKVCacheBytes(geometry: geometry)
    }

    private var weightsShare: Double {
        min(1, Double(weightsBytes) / Double(physicalMemory))
    }

    private var kvShare: Double {
        min(
            1 - weightsShare,
            Double(kvBytes) / Double(physicalMemory)
        )
    }

    private var usedShare: Double {
        weightsShare + kvShare
    }

    private var memoryWarning: String? {
        let total = kvBytes + weightsBytes
        let physical = physicalMemory
        if physical > 1, total > physical / 2 {
            return
                String(localized: "Веса и KV-кэш ≈ \(ByteSizeFormatter.label(total)) — больше половины памяти устройства (\(ByteSizeFormatter.label(physical))). Приложение может быть остановлено системой.")
        }
        if kvBytes > 1_500_000_000 {
            return
                String(localized: "KV-кэш займёт примерно \(ByteSizeFormatter.label(kvBytes)) — на телефоне это может закончиться нехваткой памяти.")
        }
        return nil
    }
}
