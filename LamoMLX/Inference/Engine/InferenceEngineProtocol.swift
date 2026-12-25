import Foundation

/// The contract the UI uses. Keeping MLX out of this protocol lets previews
/// and tests substitute a deterministic engine.
protocol InferenceEngineProtocol: Sendable {
    /// Loads a checkpoint. `toolsEnabled` is opt-out: callers can turn network
    /// tools and automatic link reading off.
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

    /// The same turn with a code-mode runtime. Legacy engines ignore it through
    /// the default implementation below, so previews and test doubles do not
    /// have to know about the agent runtime.
    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error>

    /// Runs a single utility completion on the loaded weights, outside the
    /// primary chat session, for app-side tasks such as summarizing a source.
    /// It must not pollute the user's transcript or KV cache.
    func complete(prompt: String, maxTokens: Int) async throws -> String

    /// A notebook turn: rules, compact history and retrieved passages, no
    /// tools. Runs in a session separate from the chat.
    nonisolated func stream(
        grounded request: GroundedRequest
    ) -> AsyncThrowingStream<InferenceEvent, Error>

    /// A utility completion with reasoning disabled and an explicit window.
    func complete(_ request: UtilityRequest) async throws -> String

    /// A voice-call turn: brief spoken instructions, compact call history and
    /// optional network tools. Runs in a session separate from the chat and
    /// the notebook.
    nonisolated func stream(
        voice request: VoiceRequest
    ) -> AsyncThrowingStream<InferenceEvent, Error>

    /// Reads the rules of a call before the first question is asked.
    func prepareVoice(_ request: VoiceRequest) async

    /// Frees the notebook session and its KV cache.
    func resetGroundedSession() async

    /// Frees the voice session and its KV cache.
    func resetVoiceSession() async

    /// Whether the drafter from the settings is in use by the chat session.
    func draftState() async -> DraftRuntimeState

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
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(turn: turn, images: images)
    }

    /// Test doubles answer a notebook turn through the plain prompt path.
    nonisolated func stream(
        grounded request: GroundedRequest
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(
            prompt: request.instructions + "\n\n" + request.prompt,
            images: request.images)
    }

    func complete(_ request: UtilityRequest) async throws -> String {
        try await complete(prompt: request.prompt, maxTokens: request.maxTokens)
    }

    func resetGroundedSession() async {}

    /// Test doubles answer a voice turn through the plain prompt path.
    nonisolated func stream(
        voice request: VoiceRequest
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(prompt: request.prompt, images: [])
    }

    func prepareVoice(_ request: VoiceRequest) async {}

    func resetVoiceSession() async {}

    func draftState() async -> DraftRuntimeState { .off }

    /// Text-only convenience used by smoke tests.
    nonisolated func stream(prompt: String) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(prompt: prompt, images: [])
    }
}
