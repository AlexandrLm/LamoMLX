import SwiftUI

/// Response variety: the candidate distribution in dots and the four sampling
/// controls. Each slider rings the model's recommended value on its track, so
/// how far a setting has drifted is visible at a glance.
struct GenerationSamplingSection: View {
    @Binding var draft: GenerationSettings
    let variant: ModelVariant

    private var recommended: ModelSamplingPreset { variant.recommendedSampling }

    var body: some View {
        let distribution = SamplingDistribution(
            temperature: draft.temperature,
            topP: draft.topP,
            topK: draft.topK
        )

        VStack(spacing: 0) {
            SettingsSectionLabel(title: String(localized: "Сэмплинг")) {
                HStack(alignment: .bottom, spacing: 10) {
                    Text("\(distribution.retainedCount)/\(distribution.candidateCount)")
                        .font(LAMFont.caption)
                        .foregroundStyle(LAMColor.textTertiary)
                        .monospacedDigit()
                        .contentTransition(.numericText())

                    SamplingDotHistogram(distribution: distribution)
                }
            }

            SettingsGroup {
                sliderRow(
                    title: String(localized: "Температура"),
                    help: SettingsHelp(
                        title: String(localized: "Температура"),
                        text: temperatureHelp
                    ),
                    value: binding(\.temperature),
                    range: 0...(variant.isSystem ? 1 : 2),
                    step: 0.05,
                    recommended: recommended.temperature,
                    reset: { draft.temperature = recommended.temperature }
                )

                sliderRow(
                    title: "Top-p",
                    help: SettingsHelp(
                        title: "Top-p",
                        text: String(
                            localized:
                                "Отсекает маловероятные токены по накопленной вероятности. 1,0 — без отсечения."
                        )
                    ),
                    value: binding(\.topP),
                    range: 0.1...1,
                    step: 0.05,
                    recommended: recommended.topP,
                    reset: { draft.topP = recommended.topP }
                )

                // The system has no such penalty and takes either top-p or top-k.
                if !variant.isSystem {
                    sliderRow(
                        title: String(localized: "Повторы"),
                        help: SettingsHelp(
                            title: String(localized: "Штраф за повторы"),
                            text: String(
                                localized: "1,0 — без штрафа. Выше 1,3 модель избегает повторов слишком настойчиво."
                            )
                        ),
                        value: binding(\.repetitionPenalty),
                        range: 1...1.5,
                        step: 0.05,
                        recommended: recommended.repetitionPenalty,
                        reset: { draft.repetitionPenalty = recommended.repetitionPenalty }
                    )

                    topKRow
                }
            }
        }
    }

    private var temperatureHelp: String {
        let tone = GenerationDraft.temperatureTone(draft.temperature)
        return variant.isSystem
            ? String(
                localized:
                    "0 — повторяемые ответы, 1 — самые разнообразные. Здесь: \(tone).")
            : String(
                localized:
                    "0 — повторяемые ответы, 2 — максимальная случайность. Здесь: \(tone).")
    }

    // MARK: - Rows

    private func sliderRow(
        title: String,
        help: SettingsHelp,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        recommended: Float,
        reset: @escaping () -> Void
    ) -> some View {
        let text = LAMFormat.decimal(value.wrappedValue)
        let isDefault = GenerationDraft.isSame(Float(value.wrappedValue), recommended)

        return SettingsRow {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    SettingsRowLabel(title: title, help: help)
                    Spacer(minLength: 8)
                    SettingsValue(text: text, isDefault: isDefault, onReset: reset)
                }

                LAMDotSlider(
                    value: value,
                    range: range,
                    step: step,
                    marker: Double(recommended),
                    label: title,
                    valueText: text
                )
            }
        }
    }

    private var topKRow: some View {
        let isDefault = draft.topK == recommended.topK

        return SettingsRow {
            LAMAdaptiveStack {
                SettingsRowLabel(
                    title: "Top-k",
                    help: SettingsHelp(
                        title: "Top-k",
                        text: String(
                            localized:
                                "Сколько наиболее вероятных токенов рассматривать. 0 отключает ограничение."
                        )
                    )
                )

                Spacer(minLength: 8)

                SettingsStepper(
                    canDecrease: draft.topK > 0,
                    canIncrease: draft.topK < 100,
                    decrease: { draft.topK = max(0, draft.topK - 10) },
                    increase: { draft.topK = min(100, draft.topK + 10) }
                ) {
                    SettingsValue(
                        text: "\(draft.topK)",
                        isDefault: isDefault,
                        onReset: { draft.topK = recommended.topK }
                    )
                    .frame(minWidth: 44)
                }
                .sensoryFeedback(.selection, trigger: draft.topK)
            }
        }
    }

    private func binding(_ keyPath: WritableKeyPath<GenerationSettings, Float>) -> Binding<Double> {
        Binding(
            get: { Double(draft[keyPath: keyPath]) },
            set: { draft[keyPath: keyPath] = Float($0) }
        )
    }
}
