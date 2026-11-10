import SwiftUI

extension SettingsGenerationView {
    // MARK: - Memory

    var memoryBar: some View {
        let weightsShare = min(
            1,
            Double(weightsBytes) / Double(physicalMemory)
        )
        let kvShare = min(
            1 - weightsShare,
            Double(draft.estimatedKVCacheBytes) / Double(physicalMemory)
        )
        let usedShare = weightsShare + kvShare

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(localized: "Веса и KV-кэш"))
                    .font(.system(.footnote))
                    .foregroundStyle(LAMColor.textSecondary)

                Spacer(minLength: 8)

                Text(
                    String(
                        localized:
                            "\(usedShare.formatted(.percent.precision(.fractionLength(0)))) из \(ByteSizeFormatter.label(physicalMemory))"
                    )
                )
                .font(.system(.footnote, design: .monospaced, weight: .medium))
                .foregroundStyle(usedShare > 0.5 ? LAMColor.warning : LAMColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }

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

            HStack(spacing: 14) {
                legend(
                    title: String(localized: "Веса"),
                    value: weightsBytes,
                    color: LAMColor.accent
                )
                legend(
                    title: String(localized: "KV-кэш ≈"),
                    value: draft.estimatedKVCacheBytes,
                    color: LAMColor.accent.opacity(0.35)
                )
            }
        }
        .accessibilityElement(children: .combine)
    }

    func legend(title: String, value: Int, color: Color) -> some View {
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

    var physicalMemory: Int {
        max(Int(ProcessInfo.processInfo.physicalMemory), 1)
    }

    var estimatedTotalBytes: Int {
        weightsBytes + draft.estimatedKVCacheBytes
    }

    var memoryWarning: String? {
        let total = draft.estimatedKVCacheBytes + weightsBytes
        let physical = Int(ProcessInfo.processInfo.physicalMemory)
        if physical > 0, total > physical / 2 {
            return
                String(localized: "Веса и KV-кэш ≈ \(ByteSizeFormatter.label(total)) — больше половины памяти устройства (\(ByteSizeFormatter.label(physical))). Приложение может быть остановлено системой.")
        }
        if draft.estimatedKVCacheBytes > 1_500_000_000 {
            return
                String(localized: "KV-кэш займёт примерно \(ByteSizeFormatter.label(draft.estimatedKVCacheBytes)) — на телефоне это может закончиться нехваткой памяти.")
        }
        return nil
    }
}
