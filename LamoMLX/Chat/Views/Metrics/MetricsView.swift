import SwiftUI

/// Read-only dashboard. The hero answers where the context budget goes, the
/// vitals strip keeps the four numbers users check most, and two cards below
/// group the detail in a compact layout.
///
/// System readings are polled by `MetricsSampler`; the body only formats the
/// values it receives and computes `ConversationStats` once per update.
@MainActor
struct MetricsView: View {
    let model: ChatModel

    @Environment(\.scenePhase) private var scenePhase
    @State private var sampler = MetricsSampler()

    var body: some View {
        let stats = ConversationStats(
            messages: model.messages,
            systemPrompt: model.settings.effectiveSystemPrompt,
            contextLimit: model.settings.contextTokens,
            geometry: model.variant.geometry
        )
        let phase = ModelPhaseStyle(
            phase: model.phase,
            isGenerating: model.isGenerating
        )

        NavigationStack {
            SettingsScreen(title: String(localized: "Показатели")) {
                VStack(spacing: MetricsLayout.cardSpacing) {
                    MetricsHeaderCard(
                        variantTitle: model.variant.title,
                        layers: model.variant.geometry.layerCount,
                        bits: model.variant.bits,
                        weightsBytes: model.variant.weightsBytes,
                        phase: phase,
                        stats: stats,
                        thermalState: sampler.sample.thermalState,
                        lowPowerMode: sampler.sample.lowPowerMode
                    )
                    MetricsVitalsCard(
                        memory: sampler.sample.memory,
                        stats: stats,
                        turnEnergy: model.lastTurnEnergy
                    )
                    MetricsSystemCard(sample: sampler.sample)
                    MetricsConversationCard(
                        stats: stats,
                        maxOutputTokens: model.settings.maxTokens
                    )
                    footnote
                }
            }
            .sheetCloseToolbar()
        }
        .largeSheetChrome()
        .onAppear {
            sampler.start(
                isModelLoaded: model.isReady,
                isGenerating: model.isGenerating
            )
        }
        .onDisappear {
            sampler.stop()
        }
        .onChange(of: scenePhase) { _, newPhase in
            sampler.setActive(newPhase == .active)
        }
        .onChange(of: model.isGenerating) { _, generating in
            sampler.update(
                isModelLoaded: model.isReady,
                isGenerating: generating
            )
        }
        .onChange(of: model.isReady) { _, ready in
            sampler.update(
                isModelLoaded: ready,
                isGenerating: model.isGenerating
            )
        }
    }

    private var footnote: some View {
        VStack(spacing: 6) {
            LAMDivider()

            Text(
                String(
                    localized: "Токены и KV-кэш — оценка по конфигурации модели. Скорость, токены ответа и энергия приходят от движка и системы; без системного счётчика остаются батарея и нагрев."
                )
            )
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(LAMColor.textTertiary)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.top, 0)
    }
}

// MARK: - Previews

#if DEBUG
    #Preview("Модель готова") {
        MetricsView(model: MetricsPreviewModel.make(phase: .ready))
    }

    #Preview("Идёт генерация") {
        MetricsView(
            model: MetricsPreviewModel.make(phase: .ready, isGenerating: true)
        )
    }

    #Preview("Ошибка загрузки") {
        MetricsView(
            model: MetricsPreviewModel.make(
                phase: .failed("Не хватило памяти для загрузки модели."),
                messages: false
            )
        )
    }

    @MainActor
    private enum MetricsPreviewModel {
        static func make(
            phase: ChatModel.Phase,
            isGenerating: Bool = false,
            messages: Bool = true
        ) -> ChatModel {
            let model = ChatModel(engine: PreviewInferenceEngine())
            model.phase = phase
            model.isGenerating = isGenerating

            if messages {
                model.messages = [
                    ChatMessage(
                        role: .user,
                        text: "Сколько памяти занимает модель и как быстро она отвечает?"
                    ),
                    ChatMessage(
                        role: .assistant,
                        text:
                            "Веса 4-bit занимают около одного гигабайта, а ответ "
                            + "генерируется примерно со скоростью 40 токенов в секунду.",
                        reasoning:
                            "Нужно назвать размер весов и скорость, не углубляясь "
                            + "в архитектуру.",
                        tokensPerSecond: 38.4,
                        generatedTokens: 96
                    ),
                ]
            }

            model.lastTurnEnergy = TurnEnergy(
                joules: 14.2,
                batteryDeltaPoints: -0.8
            )
            return model
        }
    }
#endif
