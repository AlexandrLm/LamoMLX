import SwiftUI

/// The models that have answered on this device, by speed: the one figure no
/// catalog can give, because it depends on the device.
struct MetricsModelsCard: View {
    static let limit = 6

    let speeds: [ModelSpeed]
    let currentID: String

    var body: some View {
        InfoCard(
            title: String(localized: "Скорость моделей"),
            icon: "chart.bar.xaxis",
            subtitle: String(localized: "на этом устройстве"),
            contentSpacing: 14
        ) {
            ForEach(speeds.prefix(Self.limit)) { row($0) }
        }
    }

    private func row(_ speed: ModelSpeed) -> some View {
        let isCurrent = speed.id == currentID

        return VStack(alignment: .leading, spacing: 4) {
            LAMAdaptiveStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ModelCatalog.variants.first { $0.id == speed.id }?.title ?? speed.id)
                    .font(LAMFont.rowTitle)
                    .foregroundStyle(LAMColor.textPrimary)
                    .lineLimit(1)
                if isCurrent { LAMBadge.active(String(localized: "сейчас")) }
                Spacer(minLength: 8)
                Text("\(MetricsFormatter.speed(speed.tokensPerSecond)) ток/с")
                    .font(LAMFont.data)
                    .foregroundStyle(LAMColor.textPrimary)
                    .layoutPriority(1)
            }

            LAMDotMeter(
                value: speed.tokensPerSecond / max(speeds.first?.tokensPerSecond ?? 1, 1),
                tint: isCurrent ? LAMColor.accent : LAMColor.textSecondary,
                rows: 2
            )
            .accessibilityHidden(true)

            Text(detail(speed))
                .font(LAMFont.caption)
                .foregroundStyle(LAMColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ speed: ModelSpeed) -> String {
        let answers = String(localized: "по \(speed.answers) ответам")
        guard let first = speed.firstOutputSeconds else { return answers }
        return String(
            localized: "первое слово через \(MetricsFormatter.seconds(first)) · \(answers)")
    }
}
