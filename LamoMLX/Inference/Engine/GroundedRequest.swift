import Foundation

/// One notebook turn. The app has already chosen what the model may read, so
/// the request carries no tools: retrieval happens before generation and the
/// model only writes the answer.
///
/// `instructions` is the stable part of the session (rules, and in full mode
/// the sources themselves). It stays identical between turns of the same
/// notebook so the engine can reuse its KV prefix. Everything that changes per
/// turn — retrieved passages and the question — goes into `prompt`.
nonisolated struct GroundedRequest: Sendable, Equatable {
    var instructions: String
    /// Compact previous turns: questions and visible answers, no passages.
    var history: [ConversationTurn]
    var prompt: String
    /// Page images for vision models, JPEG, already downscaled.
    var images: [Data]
    var sampling: ModelSamplingPreset
    var maxTokens: Int
    /// KV window of the notebook session; chosen by the notebook budget, not
    /// by the chat setting.
    var contextTokens: Int
    /// Opens the model's reasoning channel for this turn when the family has
    /// one (`enable_thinking`).
    var thinking: Bool

    init(
        instructions: String,
        history: [ConversationTurn] = [],
        prompt: String,
        images: [Data] = [],
        sampling: ModelSamplingPreset,
        maxTokens: Int,
        contextTokens: Int,
        thinking: Bool
    ) {
        self.instructions = instructions
        self.history = history
        self.prompt = prompt
        self.images = images
        self.sampling = sampling
        self.maxTokens = maxTokens
        self.contextTokens = contextTokens
        self.thinking = thinking
    }

    /// Two requests with the same key can share one session and its cache.
    var sessionKey: GroundedSessionKey {
        GroundedSessionKey(
            instructions: instructions,
            sampling: sampling,
            maxTokens: maxTokens,
            contextTokens: contextTokens,
            thinking: thinking)
    }
}

nonisolated struct GroundedSessionKey: Hashable, Sendable {
    let instructions: String
    let sampling: ModelSamplingPreset
    let maxTokens: Int
    let contextTokens: Int
    let thinking: Bool
}

/// An app-side completion: summaries, topics, suggested questions. Runs in its
/// own throwaway session and never opens a reasoning channel, so the whole
/// token budget goes into the answer.
nonisolated struct UtilityRequest: Sendable, Equatable {
    var instructions: String?
    /// Answered turns before the prompt. A small model follows them better
    /// than examples inside the prompt, which it answers all over again.
    var examples: [ConversationTurn] = []
    var prompt: String
    var maxTokens: Int
    var contextTokens: Int

    init(prompt: String, maxTokens: Int, contextTokens: Int = 4_096) {
        self.prompt = prompt
        self.maxTokens = maxTokens
        self.contextTokens = contextTokens
    }
}
