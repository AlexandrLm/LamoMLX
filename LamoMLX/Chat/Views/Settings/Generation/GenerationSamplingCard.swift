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
            icon: "dial.medium",
            spacing: 10,
            verticalPadding: 12
        ) {
            recommendationPanel

            SamplingShapeView(
                temperature: draft.temperature,
                topP: draft.topP,
                topK: draft.topK
            )

            // No dividers or icons between the controls: four labelled rows
            // with even spacing read as one group and take half the height.
            VStack(spacing: 8) {
                SliderRow(
                    title: String(localized: "Температура"),
                    valueText: GenerationDraft.decimal(draft.temperature),
                    value: temperatureBinding,
                    range: 0...2,
                    step: 0.05,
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

                SliderRow(
                    title: "Top-p",
                    valueText: GenerationDraft.decimal(draft.topP),
                    value: topPBinding,
                    range: 0.1...1,
                    step: 0.05,
                    help: SettingsHelp(
                        title: "Top-p",
                        text: String(localized: "Отсекает маловероятные токены по накопленной вероятности. 1,0 — без отсечения.")
                    ),
                    isDefault: GenerationDraft.isSame(draft.topP, recommended.topP),
                    onReset: { draft.topP = recommended.topP }
                )

                SliderRow(
                    title: String(localized: "Штраф за повторы"),
                    valueText: GenerationDraft.decimal(draft.repetitionPenalty),
                    value: repetitionBinding,
                    range: 1...1.5,
                    step: 0.05,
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
                    isDefault: draft.topK == recommended.topK,
                    onReset: { draft.topK = recommended.topK }
                )
            }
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
            text: variant.samplingRecommendationNote + "\n\n" + recommendedSummary + "\n\n"
                + String(
                    localized:
                        "Значения из карточки и generation_config.json выбранной модели. Кнопка меняет только T, top-p, top-k и штраф; лимиты ответа — ниже."
                )
        )
    }

    /// Always one line. Applied recommendations only confirm themselves;
    /// once a value drifts the same line offers to bring them back. The
    /// model card's note and the exact values sit behind `?`.
    private var recommendationPanel: some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: matchesRecommended ? "checkmark.seal.fill" : "wand.and.sparkles")
                .font(.system(size: 13))
                .foregroundStyle(matchesRecommended ? LAMColor.accent : LAMColor.textSecondary)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)

            Text(
                matchesRecommended
                    ? String(localized: "Рекомендации применены")
                    : String(localized: "Рекомендации модели")
            )
            .font(.system(.footnote, weight: .medium))
            .foregroundStyle(LAMColor.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)

            SettingsInfoButton(help: recommendationHelp, side: 16)

            Spacer(minLength: 6)

            if !matchesRecommended {
                Button {
                    withAnimation(.easeOut(duration: 0.22)) {
                        draft.applySampling(recommended)
                    }
                } label: {
                    Text(String(localized: "Применить"))
                }
                .buttonStyle(LAMSecondaryButtonStyle(compact: true))
                .transition(.opacity)
            }
        }
        .frame(minHeight: 26)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .lamPanel(
            cornerRadius: 10,
            fill: matchesRecommended
                ? LAMColor.wash(LAMColor.accent, 0.06) : LAMColor.surfaceMuted.opacity(0.55),
            border: nil
        )
        .animation(.easeOut(duration: 0.18), value: matchesRecommended)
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
