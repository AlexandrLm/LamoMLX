import SwiftUI

/// Read-only dashboard. The hero answers where the context budget goes, the
/// resources card charts memory and speed live, and two cards below group
/// the detail.
///
/// The body never reads `model.messages`: while an answer streams that array
/// changes every 40 ms. `MetricsSampler` reads the transcript and the system
/// on its own 0.5–2 s clock and publishes only values that changed, so the
/// sheet costs a couple of cheap redraws a second at most.
@MainActor
struct MetricsView: View {
    let model: ChatModel

    @Environment(\.scenePhase) private var scenePhase
    @State private var sampler = MetricsSampler()

    var body: some View {
        // Only the very first pass, before `start` publishes, reads the
        // transcript here; every later pass takes the sampler's copy.
        let stats = sampler.stats ?? ConversationStats(
            messages: model.messages,
            systemPrompt: model.settings.effectiveSystemPrompt,
            contextLimit: model.settings.contextTokens,
            geometry: model.variant.geometry,
            kvCompressed: model.variant.usesKVCompression(model.settings)
        )
        let sample = sampler.sample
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
                        thermalState: sample.thermalState,
                        lowPowerMode: sample.lowPowerMode
                    )
                    MetricsVitalsCard(
                        sample: sample,
                        timeline: sampler.timeline,
                        stats: stats,
                        liveSpeed: sampler.liveSpeed,
                        isGenerating: model.isGenerating,
                        turnEnergy: model.lastTurnEnergy
                    )
                    MetricsSystemCard(sample: sample)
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
            sampler.start(model: model)
        }
        .onDisappear {
            sampler.stop()
        }
        .onChange(of: scenePhase) { _, newPhase in
            sampler.setActive(newPhase == .active)
        }
        .onChange(of: model.isGenerating) {
            sampler.modelStateChanged()
        }
        .onChange(of: model.isReady) {
            sampler.modelStateChanged()
        }
    }

    private var footnote: some View {
        VStack(spacing: 6) {
            LAMDivider()

            Text(
                String(
                    localized: "Токены и KV-кэш — оценка по конфигурации модели. Скорость во время ответа — оценка по росту текста, точное значение приходит от движка в конце. Энергия — от системы; без системного счётчика остаются батарея и нагрев."
                )
            )
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(LAMColor.textTertiary)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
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
                // A dozen earlier turns give the speed chart something to draw.
                let speeds: [Double] = [31.2, 35.8, 33.1, 40.4, 38.9, 36.2, 41.7, 39.5, 34.8, 42.3, 40.1]
                for speed in speeds {
                    model.messages.append(ChatMessage(role: .user, text: "Вопрос"))
                    model.messages.append(
                        ChatMessage(
                            role: .assistant,
                            text: "Ответ",
                            tokensPerSecond: speed,
                            generatedTokens: 64
                        )
                    )
                }
                model.messages += [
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
