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
        VStack(alignment: .leading, spacing: 8) {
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

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(String(localized: "Веса и KV-кэш"))
                .font(.system(.footnote))
                .foregroundStyle(LAMColor.textSecondary)

            Spacer(minLength: 8)

            Text(
                String(
                    localized:
                        "\(LAMFormat.percent(usedShare)) из \(ByteSizeFormatter.label(physicalMemory))"
                )
            )
            .font(.system(.footnote, design: .monospaced, weight: .medium))
            .foregroundStyle(usedShare > 0.5 ? LAMColor.warning : LAMColor.textPrimary)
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
                value: draft.estimatedKVCacheBytes(geometry: geometry),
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

    private var weightsShare: Double {
        min(1, Double(weightsBytes) / Double(physicalMemory))
    }

    private var kvShare: Double {
        min(
            1 - weightsShare,
            Double(draft.estimatedKVCacheBytes(geometry: geometry)) / Double(physicalMemory)
        )
    }

    private var usedShare: Double {
        weightsShare + kvShare
    }

    private var memoryWarning: String? {
        let total = draft.estimatedKVCacheBytes(geometry: geometry) + weightsBytes
        let physical = physicalMemory
        if physical > 1, total > physical / 2 {
            return
                String(localized: "Веса и KV-кэш ≈ \(ByteSizeFormatter.label(total)) — больше половины памяти устройства (\(ByteSizeFormatter.label(physical))). Приложение может быть остановлено системой.")
        }
        let kvBytes = draft.estimatedKVCacheBytes(geometry: geometry)
        if kvBytes > 1_500_000_000 {
            return
                String(localized: "KV-кэш займёт примерно \(ByteSizeFormatter.label(kvBytes)) — на телефоне это может закончиться нехваткой памяти.")
        }
        return nil
    }
}
