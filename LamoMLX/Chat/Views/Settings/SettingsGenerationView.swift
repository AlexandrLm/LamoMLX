import SwiftUI

/// Sampling, output length and context budget for the next answers, as one
/// flat list on the page background: hairlines instead of cards, dot sliders
/// instead of system tracks, every value readable without opening anything.
///
/// The screen composes the sections; each section receives the draft it
/// edits.
struct SettingsGenerationView: View {
    @Binding var draft: GenerationSettings
    let variant: ModelVariant
    var physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)

    var body: some View {
        SettingsScreen(title: String(localized: "Генерация")) {
            VStack(spacing: 0) {
                header
                reasoningRow

                GenerationSamplingSection(draft: $draft, variant: variant)

                GenerationContextSection(
                    draft: $draft,
                    variant: variant,
                    physicalMemory: physicalMemory
                )

                Text(String(localized: "Применяется к следующему ответу"))
                    .font(LAMFont.mono(11))
                    .foregroundStyle(LAMColor.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 20)
            }
            .lamAnimation(.easeOut(duration: 0.2), value: isCustomized)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    reset()
                } label: {
                    Text(String(localized: "Сбросить"))
                }
                .disabled(!isCustomized)
                .help(
                    String(
                        localized:
                            "Вернуть рекомендованные для модели параметры, сохранив системный промпт"
                    )
                )
            }
        }
    }

    // MARK: - Header

    /// Whose parameters these are and whether they are still the model's
    /// own. Parameters are remembered per family, which explains why
    /// switching models changes them.
    private var header: some View {
        GenerationRow {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ModelCatalog.family(for: variant)?.title ?? variant.title)
                        .font(.system(.headline, design: .monospaced, weight: .semibold))
                        .foregroundStyle(LAMColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(String(localized: "Свои у каждого семейства моделей"))
                        .font(LAMFont.mono(11))
                        .foregroundStyle(LAMColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 8)

                status
            }
        }
    }

    /// Filled signal dot while the recommendation is in force, an empty ring
    /// once something was changed. Tapping explains where the values come
    /// from.
    private var status: some View {
        HStack(spacing: 6) {
            Group {
                if isCustomized {
                    Circle()
                        .strokeBorder(LAMColor.accent, lineWidth: 1.2)
                } else {
                    Circle()
                        .fill(LAMColor.accent)
                }
            }
            .frame(width: 7, height: 7)

            GenerationLabel(
                title: isCustomized
                    ? String(localized: "Изменены")
                    : String(localized: "Рекомендованные"),
                help: recommendationHelp,
                isSecondary: true
            )
        }
        .contentTransition(.opacity)
    }

    private var recommendationHelp: SettingsHelp {
        let sampling = variant.recommendedSampling
        let topK =
            sampling.topK == 0
            ? String(localized: "без ограничения")
            : "\(sampling.topK)"
        let summary =
            "T \(GenerationDraft.decimal(sampling.temperature)) · top-p \(GenerationDraft.decimal(sampling.topP)) · top-k \(topK) · \(String(localized: "штраф")) \(GenerationDraft.decimal(sampling.repetitionPenalty))"
        return SettingsHelp(
            title: String(localized: "Рекомендации модели"),
            text: variant.samplingRecommendationNote + "\n\n" + summary + "\n\n"
                + String(
                    localized:
                        "Значения из карточки и generation_config.json выбранной модели. Кольцо на слайдере отмечает рекомендованное значение; «Сбросить» возвращает всё сразу."
                )
        )
    }

    // MARK: - Reasoning

    private var reasoningRow: some View {
        GenerationRow {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    GenerationLabel(
                        title: String(localized: "Рассуждения"),
                        help: SettingsHelp(
                            title: String(localized: "Рассуждения"),
                            text: String(
                                localized:
                                    "Модель сначала пишет ход мысли (блок «Размышления»), потом ответ. Точнее на задачах и коде, но первый токен ответа появляется позже. Выключено — модель отвечает сразу."
                            )
                        )
                    )

                    Text(
                        draft.thinkingEnabled
                            ? String(localized: "Думает перед ответом")
                            : String(localized: "Отвечает сразу")
                    )
                    .font(LAMFont.mono(11))
                    .foregroundStyle(LAMColor.textTertiary)
                    .contentTransition(.opacity)
                }

                Spacer(minLength: 8)

                Toggle("", isOn: $draft.thinkingEnabled)
                    .labelsHidden()
                    .tint(LAMColor.accent)
                    .accessibilityLabel(String(localized: "Рассуждения"))
            }
        }
    }

    // MARK: - State

    private var isCustomized: Bool {
        GenerationDraft.isCustomized(
            draft, for: variant, physicalMemory: physicalMemory)
    }

    /// Keeps the prompt when the numeric settings go back to the model's
    /// recommendations.
    private func reset() {
        var reset = variant.recommendedSettings(physicalMemory: physicalMemory)
        reset.systemPrompt = draft.systemPrompt
        withAnimation(.easeOut(duration: 0.2)) {
            draft = reset
        }
    }
}

#if DEBUG
    #Preview("Генерация") {
        @Previewable @State var draft = ModelVariant.fourBit.recommendedSettings(
            physicalMemory: 8 << 30)
        NavigationStack {
            SettingsGenerationView(draft: $draft, variant: .fourBit, physicalMemory: 8 << 30)
        }
    }

    #Preview("Генерация · изменены") {
        @Previewable @State var draft: GenerationSettings = {
            var settings = ModelVariant.fourBit.recommendedSettings(physicalMemory: 8 << 30)
            settings.temperature = 0.8
            settings.topP = 0.9
            settings.topK = 30
            return settings
        }()
        NavigationStack {
            SettingsGenerationView(draft: $draft, variant: .fourBit, physicalMemory: 8 << 30)
        }
    }
#endif
