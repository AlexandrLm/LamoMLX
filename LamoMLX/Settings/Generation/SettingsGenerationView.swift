import SwiftUI

/// Sampling, output length and context budget for the next answers: dot
/// sliders instead of system tracks, every value readable without opening
/// anything.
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
                if variant.supportsReasoning {
                    SettingsGroup { reasoningRow }
                }

                GenerationSamplingSection(draft: $draft, variant: variant)

                GenerationContextSection(
                    draft: $draft,
                    variant: variant,
                    physicalMemory: physicalMemory
                )

                SettingsFootnote(text: String(localized: "Применяется к следующему ответу"))
            }
            .lamAnimation(LAMMotion.fade, value: isCustomized)
        }
        .toolbar {
            if isCustomized {
                ToolbarItem(placement: .primaryAction) {
                    Button(String(localized: "Сбросить")) { reset() }
                        .help(
                            String(
                                localized:
                                    "Вернуть рекомендованные для модели параметры, сохранив системный промпт"
                            )
                        )
                }
            }
        }
    }

    // MARK: - Header

    /// Whose parameters these are and whether they are still the model's
    /// own. Parameters are remembered per family, which explains why
    /// switching models changes them.
    private var header: some View {
        SettingsHeaderRow(
            title: ModelCatalog.family(for: variant)?.title ?? variant.title,
            subtitle: String(localized: "Свои у каждого семейства моделей"),
            status: isCustomized
                ? String(localized: "Изменены") : String(localized: "Рекомендованные"),
            isActive: !isCustomized,
            statusHelp: recommendationHelp
        )
    }

    private var recommendationHelp: SettingsHelp {
        guard !variant.isSystem else {
            return SettingsHelp(
                title: String(localized: "Рекомендации модели"),
                text: variant.samplingRecommendationNote)
        }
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
        SettingsToggleRow(
            title: String(localized: "Рассуждения"),
            isOn: $draft.thinkingEnabled,
            help: SettingsHelp(
                title: String(localized: "Рассуждения"),
                text: String(
                    localized:
                        "Модель сначала пишет ход мысли (блок «Размышления»), потом ответ. Точнее на задачах и коде, но первый токен ответа появляется позже. Выключено — модель отвечает сразу."
                )
            ),
            detail: draft.thinkingEnabled
                ? String(localized: "Думает перед ответом") : String(localized: "Отвечает сразу")
        )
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
        withLAMAnimation(LAMMotion.fade) {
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
