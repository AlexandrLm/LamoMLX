import Foundation

@testable import LamoMLX

/// Deterministic engine for the mini-app project integration test. It is a
/// value type so the nonisolated stream can read the answer without actor hops.
struct ProjectAnswerEngine: InferenceEngineProtocol {
    let answer: String

    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {}

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}

    nonisolated func stream(
        prompt: String,
        images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.text(answer))
            continuation.finish()
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
