import SwiftUI

/// Read-only dashboard. The overview answers the four questions users ask most
/// often — memory, context, speed and cache — and the cards below add detail
/// without turning the screen into a wall of numbers.
///
/// System readings are polled by `MetricsSampler`; the body only formats the
/// values it receives and computes `ConversationStats` once per update.
@MainActor
struct MetricsView: View {
    let model: ChatModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var sampler = MetricsSampler()

    var body: some View {
        let stats = ConversationStats(
            messages: model.messages,
            systemPrompt: model.settings.effectiveSystemPrompt,
            contextLimit: model.settings.contextTokens
        )
        let phase = ModelPhaseStyle(
            phase: model.phase,
            isGenerating: model.isGenerating
        )

        NavigationStack {
            ScrollView {
                VStack(spacing: MetricsLayout.cardSpacing) {
                    MetricsHeaderCard(
                        variantTitle: model.variant.title,
                        layers: ModelGeometry.layerCount,
                        weightsBytes: model.variant.weightsBytes,
                        phase: phase,
                        stats: stats,
                        thermalState: sampler.sample.thermalState,
                        lowPowerMode: sampler.sample.lowPowerMode
                    )
                    MetricsSummaryCard(
                        memory: sampler.sample.memory,
                        stats: stats
                    )
                    MetricsMemoryCard(sample: sampler.sample)
                    MetricsEnergyCard(
                        sample: sampler.sample,
                        turnEnergy: model.lastTurnEnergy,
                        lastTurnUsedTools: stats.lastAnswerUsedTools
                    )
                    MetricsConversationCard(stats: stats)
                    footnote
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 28)
                .frame(maxWidth: MetricsLayout.contentWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(Color.screenBackground.ignoresSafeArea())
            .navigationTitle(String(localized: "Показатели"))
            .modifier(MetricsNavigationChrome())
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Готово")) {
                        dismiss()
                    }
                    .font(.system(.footnote, weight: .medium))
                    .tint(LAMColor.textPrimary)
                }
            }
        }
        .modifier(MetricsSheetChrome())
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
        VStack(spacing: 10) {
            LAMDivider()

            Text(
                String(
                    localized: "Токены контекста и KV-кэш — оценка по конфигурации модели. Сгенерированные токены и скорость приходят от движка. Энергия — системный счётчик Darwin; если он недоступен, остаются батарея и нагрев."
                )
            )
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(LAMColor.textTertiary)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }
}

// MARK: - Platform chrome

private struct MetricsNavigationChrome: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(LAMColor.background, for: .navigationBar)
        #else
            content
        #endif
    }
}

private struct MetricsSheetChrome: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(LAMColor.background)
        #else
            content
        #endif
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
