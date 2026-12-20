import Foundation

/// One turn of the voice call. Runs in a separate session on the loaded
/// weights: its own spoken-style instructions, compact call history,
/// optional network tools and no images. It never writes to the chat
/// transcript or its KV cache.
nonisolated struct VoiceRequest: Sendable, Equatable {
    var instructions: String
    var history: [ConversationTurn]
    var prompt: String
    var sampling: ModelSamplingPreset
    var maxTokens: Int
    var contextTokens: Int
    var thinking: Bool
    var toolsEnabled: Bool = true

    /// Two requests with the same key can share one voice session and its
    /// cached prompt prefix.
    var sessionKey: VoiceSessionKey {
        VoiceSessionKey(
            instructions: instructions,
            sampling: sampling,
            maxTokens: maxTokens,
            contextTokens: contextTokens,
            thinking: thinking,
            toolsEnabled: toolsEnabled)
    }
}

nonisolated struct VoiceSessionKey: Hashable, Sendable {
    let instructions: String
    let sampling: ModelSamplingPreset
    let maxTokens: Int
    let contextTokens: Int
    let thinking: Bool
    let toolsEnabled: Bool
}
