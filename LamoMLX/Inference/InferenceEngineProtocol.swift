import Foundation

/// The contract the UI uses. Keeping MLX out of this protocol lets previews
/// and tests substitute a deterministic engine.
protocol InferenceEngineProtocol: Sendable {
    func load(
        modelID: String,
        settings: GenerationSettings,
        history: [ConversationTurn],
        progress: @Sendable @escaping (Double) -> Void
    ) async throws

    /// Replaces the chat session with new parameters while keeping the loaded
    /// weights. Used when generation settings change during a live chat.
    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws

    func stream(prompt: String) -> AsyncThrowingStream<InferenceEvent, Error>

    func clear() async
    func unload() async
    func runSmokeTest() async
}
