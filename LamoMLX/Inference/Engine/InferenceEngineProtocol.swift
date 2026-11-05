import Foundation

/// The contract the UI uses. Keeping MLX out of this protocol lets previews
/// and tests substitute a deterministic engine.
protocol InferenceEngineProtocol: Sendable {
    /// Loads a checkpoint. `toolsEnabled` is opt-out: benchmark sessions turn
    /// network tools and automatic link reading off so their results do not
    /// depend on the internet.
    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws

    /// Replaces the chat session with new parameters while keeping the loaded
    /// weights. Used when generation settings change during a live chat.
    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws

    /// Live settings that do not require reloading weights. Defaults are
    /// no-ops so previews and test doubles do not have to implement them.
    func setToolsEnabled(_ enabled: Bool) async
    func setAutoReadLinksEnabled(_ enabled: Bool) async
    func setSearchConfiguration(_ configuration: SearchConfiguration) async

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error>

    /// A structured user turn. The engine can place attachments and an
    /// automatically read page before the question instead of appending them
    /// after it. Test doubles fall back to the plain prompt overload.
    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error>

    /// The same turn with a bound local memory lookup. Engines that do not
    /// support the tool fall back to the provider-less overload.
    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?
    ) -> AsyncThrowingStream<InferenceEvent, Error>

    /// The same turn with a code-mode runtime. Legacy engines ignore it through
    /// the default implementation below, so previews and test doubles do not
    /// have to know about the agent runtime.
    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?,
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error>

    /// Runs a single utility completion on the loaded weights, outside the
    /// primary chat session. Used by memory extraction; it must not pollute the
    /// user's transcript or KV cache.
    func complete(prompt: String, maxTokens: Int) async throws -> String

    func clear() async
    func unload() async
    func runSmokeTest() async
}

extension InferenceEngineProtocol {
    /// Regular chat sessions keep the tools available.
    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        try await load(
            model: model,
            settings: settings,
            history: history,
            toolsEnabled: true,
            progress: progress
        )
    }

    func setToolsEnabled(_ enabled: Bool) async {}
    func setAutoReadLinksEnabled(_ enabled: Bool) async {}
    func setSearchConfiguration(_ configuration: SearchConfiguration) async {}

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(prompt: turn.prompt(), images: images)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(turn: turn, images: images)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?,
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(turn: turn, images: images, memorySearch: memorySearch)
    }

    /// Text-only convenience used by benchmarks and smoke tests.
    nonisolated func stream(prompt: String) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(prompt: prompt, images: [])
    }
}
