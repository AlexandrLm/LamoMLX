import SwiftUI

/// Response variety: the active model's recommendation and the four sampling
/// controls. Recommended values come from the model card, so they change
/// together with the selected checkpoint.
struct GenerationSamplingCard: View {
    @Binding var draft: GenerationSettings
    let variant: ModelVariant

    private var recommended: ModelSamplingPreset { variant.recommendedSampling }

    private var matchesRecommended: Bool {
        GenerationDraft.isRecommendedSampling(draft, for: variant)
    }

    var body: some View {
        SettingsCard(
            title: String(localized: "Сэмплинг"),
            icon: "dial.medium"
        ) {
            recommendationPanel

            LAMDivider()

            SamplingShapeView(
                temperature: draft.temperature,
                topP: draft.topP,
                topK: draft.topK
            )

            LAMDivider()

            SliderRow(
                title: String(localized: "Температура"),
                valueText: GenerationDraft.decimal(draft.temperature),
                value: temperatureBinding,
                range: 0...2,
                step: 0.05,
                icon: "thermometer.medium",
                help: SettingsHelp(
                    title: String(localized: "Температура"),
                    text: String(
                        localized:
                            "0 — повторяемые ответы, 2 — максимальная случайность. Здесь: \(GenerationDraft.temperatureTone(draft.temperature))."
                    )
                ),
                isDefault: GenerationDraft.isSame(draft.temperature, recommended.temperature),
                onReset: { draft.temperature = recommended.temperature }
            )

            LAMDivider()

            SliderRow(
                title: "Top-p",
                valueText: GenerationDraft.decimal(draft.topP),
                value: topPBinding,
                range: 0.1...1,
                step: 0.05,
                icon: "chart.line.downtrend.xyaxis",
                help: SettingsHelp(
                    title: "Top-p",
                    text: String(localized: "Отсекает маловероятные токены по накопленной вероятности. 1,0 — без отсечения.")
                ),
                isDefault: GenerationDraft.isSame(draft.topP, recommended.topP),
                onReset: { draft.topP = recommended.topP }
            )

            LAMDivider()

            GenerationStepRow(
                title: "Top-k",
                help: SettingsHelp(
                    title: "Top-k",
                    text: String(localized: "Сколько наиболее вероятных токенов рассматривать. 0 отключает ограничение.")
                ),
                valueText: "\(draft.topK)",
                value: $draft.topK,
                range: 0...100,
                step: 10,
                icon: "list.number",
                isDefault: draft.topK == recommended.topK,
                onReset: { draft.topK = recommended.topK }
            )

            LAMDivider()

            SliderRow(
                title: String(localized: "Штраф за повторы"),
                valueText: GenerationDraft.decimal(draft.repetitionPenalty),
                value: repetitionBinding,
                range: 1...1.5,
                step: 0.05,
                icon: "arrow.triangle.2.circlepath",
                help: SettingsHelp(
                    title: String(localized: "Штраф за повторы"),
                    text: String(localized: "1,0 — без штрафа. Выше 1,3 модель избегает повторов слишком настойчиво.")
                ),
                isDefault: GenerationDraft.isSame(
                    draft.repetitionPenalty,
                    recommended.repetitionPenalty
                ),
                onReset: { draft.repetitionPenalty = recommended.repetitionPenalty }
            )
        }
    }

    // MARK: - Recommendation

    private var recommendedSummary: String {
        let topK =
            recommended.topK == 0
            ? String(localized: "без ограничения")
            : "\(recommended.topK)"
        return "T \(GenerationDraft.decimal(recommended.temperature)) · top-p \(GenerationDraft.decimal(recommended.topP)) · top-k \(topK) · \(String(localized: "штраф")) \(GenerationDraft.decimal(recommended.repetitionPenalty))"
    }

    private var recommendationHelp: SettingsHelp {
        SettingsHelp(
            title: String(localized: "Рекомендации модели"),
            text: recommendedSummary + "\n\n"
                + String(
                    localized:
                        "Значения из карточки и generation_config.json выбранной модели. Кнопка меняет только T, top-p, top-k и штраф; лимиты ответа — ниже."
                )
        )
    }

    /// Applied recommendations need no panel: one confirming line with the
    /// details behind `?`. The full panel with its button appears only once
    /// a value drifts away, which is the only time it asks for an action.
    @ViewBuilder
    private var recommendationPanel: some View {
        if matchesRecommended {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(LAMColor.accent)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Рекомендации применены"))
                        .font(.system(.footnote, weight: .medium))
                        .foregroundStyle(LAMColor.textPrimary)

                    Text(variant.samplingRecommendationNote)
                        .font(LAMFont.body(11.5))
                        .foregroundStyle(LAMColor.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                SettingsInfoButton(help: recommendationHelp, side: 16)
            }
            .padding(10)
            .lamPanel(cornerRadius: 12, fill: LAMColor.wash(LAMColor.accent, 0.06), border: nil)
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                CardSectionHeader(
                    title: String(localized: "Рекомендации модели"),
                    help: recommendationHelp
                )

                Text(recommendedSummary)
                    .font(LAMFont.mono(10.5))
                    .foregroundStyle(LAMColor.textPrimary)
                    .monospacedDigit()

                Text(variant.samplingRecommendationNote)
                    .font(LAMFont.body(12))
                    .foregroundStyle(LAMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button(String(localized: "Применить рекомендации")) {
                    withAnimation(.easeOut(duration: 0.22)) {
                        draft.applySampling(recommended)
                    }
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
            }
            .padding(10)
            .lamSurface(
                RoundedRectangle(cornerRadius: 12, style: .continuous),
                fill: LAMColor.surfaceMuted.opacity(0.7),
                border: LAMColor.border,
                borderWidth: 0.75
            )
        }
    }

    // MARK: - Bindings

    private var temperatureBinding: Binding<Double> {
        Binding(
            get: { Double(draft.temperature) },
            set: { draft.temperature = Float($0) }
        )
    }

    private var topPBinding: Binding<Double> {
        Binding(
            get: { Double(draft.topP) },
            set: { draft.topP = Float($0) }
        )
    }

    private var repetitionBinding: Binding<Double> {
        Binding(
            get: { Double(draft.repetitionPenalty) },
            set: { draft.repetitionPenalty = Float($0) }
        )
    }
}
