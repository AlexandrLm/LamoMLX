import SwiftUI

struct SamplingShapeView: View {
    let temperature: Float
    let topP: Float
    let topK: Int

    private var distribution: SamplingDistribution {
        SamplingDistribution(
            temperature: temperature,
            topP: topP,
            topK: topK
        )
    }

    private var signature: String {
        "\(temperature)-\(topP)-\(topK)"
    }

    var body: some View {
        let data = distribution

        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    CardSectionLabel(title: String(localized: "Форма выборки"))

                    Text(data.title)
                        .font(.system(.footnote, weight: .medium))
                        .foregroundStyle(LAMColor.textPrimary)
                }

                Spacer(minLength: 8)

                Text("\(data.retainedCount)/\(data.candidateCount)")
                    .font(.system(.caption2, design: .monospaced, weight: .medium))
                    .foregroundStyle(LAMColor.textSecondary)
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LAMColor.surfaceMuted, in: Capsule())
                    .overlay(Capsule().strokeBorder(LAMColor.border, lineWidth: 0.75))
                    .fixedSize()
            }

            HStack(alignment: .bottom, spacing: 3) {
                ForEach(data.bars) { bar in
                    Capsule()
                        .fill(
                            bar.isRetained
                                ? LAMColor.accent
                                : LAMColor.textTertiary.opacity(0.45)
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: max(3, 30 * bar.fraction))
                }
            }
            .frame(height: 32, alignment: .bottom)
            .animation(.easeOut(duration: 0.22), value: signature)

            HStack(spacing: 12) {
                legendItem(color: LAMColor.accent, text: String(localized: "в выборке"))
                legendItem(
                    color: LAMColor.textTertiary.opacity(0.45),
                    text: String(localized: "отсечено")
                )

                Spacer(minLength: 0)

                Text(String(localized: "схема"))
                    .font(LAMFont.mono(8.5))
                    .foregroundStyle(LAMColor.textTertiary)
            }
        }
        .padding(10)
        .lamPanel(cornerRadius: 12, fill: LAMColor.surfaceMuted.opacity(0.55))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Форма выборки"))
        .accessibilityValue(
            String(localized: "\(data.title). \(data.retainedCount) из \(data.candidateCount) вариантов проходят фильтры.")
        )
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)

            Text(text)
                .font(LAMFont.mono(8.5))
                .foregroundStyle(LAMColor.textTertiary)
                .lineLimit(1)
        }
    }
}
