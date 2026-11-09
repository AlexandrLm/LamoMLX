#if DEBUG
    import Foundation

    /// Deterministic engine used by Xcode previews; it never touches MLX.
    struct PreviewInferenceEngine: InferenceEngineProtocol {
        func load(
            model: ModelVariant,
            settings: GenerationSettings,
            history: [ConversationTurn],
            toolsEnabled: Bool,
            progress: @Sendable @escaping (Double) -> Void
        ) async throws {
            progress(1)
        }

        func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}

        nonisolated func stream(
            prompt: String, images: [Data]
        ) -> AsyncThrowingStream<InferenceEvent, Error> {
            AsyncThrowingStream { continuation in
                let task = Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    continuation.yield(
                        .reasoning(
                            "Превью: пользователь спрашивает «\(prompt)». Отвечу коротко и по-русски."
                        )
                    )

                    try? await Task.sleep(for: .milliseconds(400))
                    continuation.yield(
                        .text("Это ответ фейкового движка. MLX в превью не загружается."))
                    continuation.yield(
                        .info(
                            InferenceInfo(
                                tokensPerSecond: 42,
                                generatedTokens: 12,
                                stopReason: .stop
                            )
                        )
                    )
                    continuation.finish()
                }
                continuation.onTermination = { @Sendable _ in
                    task.cancel()
                }
            }
        }

        func complete(prompt: String, maxTokens: Int) async throws -> String {
            "semantic|пользователь|предпочитает|краткие ответы|0.8|0.8|краткие ответы"
        }

        func clear() async {}
        func unload() async {}
        func runSmokeTest() async {}
    }
#endif
