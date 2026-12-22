import Foundation

import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM

/// Owns the MLX container and chat session. All generation runs inside this
/// actor, so the UI never shares mutable model state with decoding work.
actor InferenceEngine: InferenceEngineProtocol {
    var container: ModelContainer?
    var session: ChatSession?
    /// Notebook conversation on the same weights. Kept apart from `session`
    /// so a notebook turn never leaks into the chat transcript.
    var groundedSession: ChatSession?
    var groundedSessionKey: GroundedSessionKey?
    /// Voice call session on the same weights. Kept apart from the chat and
    /// notebook sessions so a spoken answer never leaks into the chat.
    var voiceSession: ChatSession?
    var voiceSessionKey: VoiceSessionKey?
    /// The checkpoint the live session was built from, so a second `load`
    /// cannot silently keep an older model.
    var loadedModelID: String?
    /// Settings the live session was built from. `clear` rebuilds the session
    /// instead of sending a non-Sendable `ChatSession` off the actor.
    var sessionSettings: GenerationSettings?
    /// Drafter of the chat session and why it may be missing; see
    /// `InferenceEngine+Draft.swift`.
    var draft: LoadedDraft?
    var draftRuntimeState = DraftRuntimeState.off
    var isGenerating = false
    /// Active utility completions sharing the container.
    /// An interactive stream bumps `interruptedBeforeUtilityGeneration` to
    /// preempt them instead of waiting behind up to 256 background tokens.
    var utilityGeneration: UInt64 = 0
    var activeUtilityCount = 0
    var interruptedBeforeUtilityGeneration: UInt64 = 0
    /// Callers can opt out of network tools and automatic link reading.
    var toolsEnabled = true
    var autoReadLinksEnabled = true
    var searchConfiguration = SearchConfiguration.defaults
    /// Current context budget, used to keep an automatically read page from
    /// crowding out the answer on small-context devices.
    var contextTokens = ModelCatalog.defaultContextTokens
    /// Callers waiting for the active stream to unwind before touching the
    /// session; `ChatSession` is not thread-safe.
    var idleWaiters: [CheckedContinuation<Void, Never>] = []

    // MARK: - Session lifecycle

    func clear() async {
        // Waiting keeps a clear from being silently skipped mid-generation.
        await waitUntilIdle()
        guard session != nil, let container, let settings = sessionSettings else {
            return
        }
        // Rebuilding replaces the KV cache and history while keeping the
        // loaded weights. Calling `await session.clear()` would send a
        // non-Sendable `ChatSession` outside the actor, and actor reentrancy
        // during that await could touch it concurrently.
        session = makeSession(
            container: container, settings: settings, history: [],
            variant: loadedVariant,
            additionalContext: loadedVariant?.chatTemplateContext(thinking: settings.thinkingEnabled))
    }

    func unload() async {
        // Dropping the session while decoding would corrupt MLX state.
        await waitUntilIdle()
        session = nil
        groundedSession = nil
        groundedSessionKey = nil
        voiceSession = nil
        voiceSessionKey = nil
        sessionSettings = nil
        draft = nil
        draftRuntimeState = .off
        container = nil
        loadedModelID = nil
        // MLX keeps a pool of GPU buffers outside Swift's object graph; dropping
        // the session and container is not enough to return that memory.
        Memory.clearCache()
    }
}
