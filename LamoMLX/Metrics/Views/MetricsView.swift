import SwiftUI

/// Everything the app measures about the open chat and the model: how full the
/// window is, where the time of the last answer went, speed and memory live,
/// the models compared, and the device underneath.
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
        NavigationStack {
            SettingsScreen(title: String(localized: "Показатели")) {
                if sampler.hasReading { cards }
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

    private var cards: some View {
        let sample = sampler.sample
        let stats = sampler.stats

        return VStack(spacing: LAMSpace.cards) {
            MetricsHeaderCard(
                variant: model.variant,
                phase: ModelPhaseStyle(phase: model.phase, isGenerating: model.isGenerating),
                context: sampler.context,
                summarizedCount: model.summarizedMessageCount,
                thermalState: sample.thermalState,
                lowPowerMode: sample.lowPowerMode
            )
            if let answer = sampler.liveAnswer ?? stats.lastAnswer {
                MetricsAnswerCard(
                    answer: answer,
                    isLive: sampler.liveAnswer != nil,
                    stopReason: stats.lastStopReason
                )
            }
            MetricsVitals(
                sample: sample,
                timeline: sampler.timeline,
                stats: stats,
                liveSpeed: sampler.liveSpeed
            )
            // A single model has nothing to be compared with.
            if sampler.modelSpeeds.count > 1 {
                MetricsModelsCard(speeds: sampler.modelSpeeds, currentID: model.variant.id)
            }
            if stats.messageCount > 0 {
                MetricsConversationCard(stats: stats)
            }
            MetricsSystemCard(
                sample: sample, context: sampler.context, variant: model.variant,
                settings: model.settings)
            footnote
        }
    }

    private var footnote: some View {
        SettingsFootnote(
            text: String(
                localized: "Числа со знаком ≈ — оценка: точные приходят от модели, когда она заканчивает ответ. Все показатели остаются на этом устройстве."
            ))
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
            if isGenerating {
                let now = ProcessInfo.processInfo.systemUptime
                var meter = AnswerMeter(modelID: model.variant.id, startedAt: now - 6)
                meter.observe(.reasoning(String(repeating: "а", count: 120)), at: now - 5.2)
                meter.observe(.text(String(repeating: "б", count: 260)), at: now - 3)
                meter.observe(.text("…"), at: now)
                model.answerMeter = meter
            }

            if messages {
                // A dozen earlier turns give the speed chart something to draw.
                let speeds: [Double] = [31.2, 35.8, 33.1, 40.4, 38.9, 36.2, 41.7, 39.5, 34.8, 42.3, 40.1]
                for speed in speeds {
                    model.messages.append(ChatMessage(role: .user, text: "Вопрос"))
                    model.messages.append(
                        ChatMessage(
                            role: .assistant,
                            text: "Ответ",
                            metrics: .sample(speed: speed, tokens: 64)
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
                        metrics: .sample(speed: 38.4, tokens: 96, reasoning: 0.9)
                    ),
                ]
            }
            return model
        }
    }
#endif
