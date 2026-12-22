import Foundation

/// Everything the metrics screen needs from the transcript, computed once per
/// update instead of once per card.
///
/// The context estimate walks UTF-8 bytes rather than grapheme clusters:
/// `String.count` is O(n) over composed characters, and this value updates
/// while an answer streams in. Context counts only visible text, matching what
/// `ChatModel.conversationTurns` replays; reasoning is not part of the session
/// history.
nonisolated struct ConversationStats: Equatable {
    let messageCount: Int
    let characterCount: Int
    let promptCharacterCount: Int
    let estimatedContextTokens: Int
    /// Estimated tokens of each context layer. They add up to
    /// `estimatedContextTokens` apart from per-layer rounding.
    let promptTokens: Int
    let userTokens: Int
    let assistantTokens: Int
    let generatedTokens: Int
    let lastAnswerTokens: Int?
    let lastAnswerTokensAreExact: Bool
    let lastAnswerSpeed: Double?
    /// Mean decode speed across every answer that reported one.
    let averageSpeed: Double?
    /// Decode speeds of the most recent answers, oldest first. Feeds the
    /// speed chart, which shows as many as fit across the panel.
    let recentSpeeds: [Double]
    /// Tokens per pass in the last answer when a drafter helped.
    let lastDraftTokensPerPass: Double?
    let lastStopReason: InferenceInfo.StopReason?
    let lastAnswerUsedTools: Bool
    /// Total tool calls recorded in this conversation.
    let toolCallCount: Int
    let contextLimit: Int
    /// Approximate tokens left before the context window is full.
    let remainingContextTokens: Int
    let geometry: ModelGeometry
    /// Long-context compression is on for this session.
    let kvCompressed: Bool

    init(
        messages: [ChatMessage],
        systemPrompt: String?,
        contextLimit: Int,
        geometry: ModelGeometry = .lfm3,
        kvCompressed: Bool = false
    ) {
        let resolvedContextLimit = max(contextLimit, 1)
        self.contextLimit = resolvedContextLimit
        self.geometry = geometry
        self.kvCompressed = kvCompressed
        self.messageCount = messages.count

        let prompt = systemPrompt ?? ""
        self.promptCharacterCount = prompt.count

        var characters = 0
        var bytes = prompt.utf8.count
        let promptBytes = bytes
        var userBytes = 0
        var assistantBytes = 0
        var generated = 0
        var toolCalls = 0
        var speeds: [Double] = []

        for message in messages {
            characters += message.textCharacterCount
            let messageBytes = message.textUTF8Count
            bytes += messageBytes
            toolCalls += message.toolActivities.count
            switch message.role {
            case .user:
                userBytes += messageBytes
            case .assistant:
                assistantBytes += messageBytes
                if let speed = message.tokensPerSecond, speed.isFinite, speed >= 0 {
                    speeds.append(speed)
                }
            }
            if let tokens = message.generatedTokens {
                generated += max(0, tokens)
            }
        }

        let estimatedContext = MetricsFormatter.estimatedTokens(utf8Bytes: bytes)
        self.characterCount = characters
        self.estimatedContextTokens = estimatedContext
        self.promptTokens = MetricsFormatter.estimatedTokens(utf8Bytes: promptBytes)
        self.userTokens = MetricsFormatter.estimatedTokens(utf8Bytes: userBytes)
        self.assistantTokens = MetricsFormatter.estimatedTokens(utf8Bytes: assistantBytes)
        self.generatedTokens = generated
        self.averageSpeed = speeds.isEmpty
            ? nil : speeds.reduce(0, +) / Double(speeds.count)
        self.recentSpeeds = Array(speeds.suffix(Self.recentSpeedLimit))
        self.toolCallCount = toolCalls
        self.remainingContextTokens = max(
            resolvedContextLimit - estimatedContext, 0
        )

        let lastAnswer = messages.last(where: { $0.role == .assistant })
        if let tokens = lastAnswer?.generatedTokens {
            self.lastAnswerTokens = max(0, tokens)
            self.lastAnswerTokensAreExact = true
        } else if let lastAnswer {
            self.lastAnswerTokens = MetricsFormatter.estimatedTokens(
                utf8Bytes: lastAnswer.textUTF8Count)
            self.lastAnswerTokensAreExact = false
        } else {
            self.lastAnswerTokens = nil
            self.lastAnswerTokensAreExact = false
        }

        self.lastAnswerSpeed = messages.last(where: {
            $0.role == .assistant && $0.tokensPerSecond != nil
        })?.tokensPerSecond
        self.lastDraftTokensPerPass = lastAnswer?.draftTokensPerPass
        self.lastStopReason = lastAnswer?.stopReason
        self.lastAnswerUsedTools = !(lastAnswer?.toolActivities.isEmpty ?? true)
    }

    /// More answers than a phone-width panel has columns for.
    static let recentSpeedLimit = 40

    var contextFraction: Double {
        MetricsFormatter.contextFraction(tokens: estimatedContextTokens, limit: contextLimit)
    }

    var pressure: MetricsFormatter.Pressure {
        MetricsFormatter.pressure(contextFraction)
    }

    var estimatedKVCacheBytes: Int {
        kvCacheBytes(min(estimatedContextTokens, contextLimit))
    }

    var maxKVCacheBytes: Int {
        kvCacheBytes(contextLimit)
    }

    private func kvCacheBytes(_ tokens: Int) -> Int {
        kvCompressed
            ? geometry.compressedKVCacheBytes(contextTokens: tokens)
            : geometry.kvCacheBytes(contextTokens: tokens)
    }
}
