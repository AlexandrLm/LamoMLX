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
    let generatedTokens: Int
    let lastAnswerTokens: Int?
    let lastAnswerTokensAreExact: Bool
    let lastAnswerSpeed: Double?
    let lastAnswerUsedTools: Bool
    let contextLimit: Int

    init(messages: [ChatMessage], systemPrompt: String?, contextLimit: Int) {
        self.contextLimit = max(contextLimit, 1)
        self.messageCount = messages.count

        let prompt = systemPrompt ?? ""
        self.promptCharacterCount = prompt.count

        var characters = 0
        var bytes = prompt.utf8.count
        var generated = 0

        for message in messages {
            characters += message.text.count
            bytes += message.text.utf8.count
            if let tokens = message.generatedTokens {
                generated += max(0, tokens)
            }
        }

        self.characterCount = characters
        self.estimatedContextTokens = MetricsFormatter.estimatedTokens(utf8Bytes: bytes)
        self.generatedTokens = generated

        let lastAnswer = messages.last(where: { $0.role == .assistant })
        if let tokens = lastAnswer?.generatedTokens {
            self.lastAnswerTokens = max(0, tokens)
            self.lastAnswerTokensAreExact = true
        } else if let lastAnswer {
            self.lastAnswerTokens = MetricsFormatter.estimatedTokens(text: lastAnswer.text)
            self.lastAnswerTokensAreExact = false
        } else {
            self.lastAnswerTokens = nil
            self.lastAnswerTokensAreExact = false
        }

        self.lastAnswerSpeed = messages.last(where: {
            $0.role == .assistant && $0.tokensPerSecond != nil
        })?.tokensPerSecond
        self.lastAnswerUsedTools = !(lastAnswer?.toolActivities.isEmpty ?? true)
    }

    var contextFraction: Double {
        MetricsFormatter.contextFraction(tokens: estimatedContextTokens, limit: contextLimit)
    }

    var contextPercent: Int {
        MetricsFormatter.percent(contextFraction)
    }

    var pressure: MetricsFormatter.Pressure {
        MetricsFormatter.pressure(contextFraction)
    }

    var estimatedKVCacheBytes: Int {
        ModelGeometry.kvCacheBytes(contextTokens: min(estimatedContextTokens, contextLimit))
    }

    var maxKVCacheBytes: Int {
        ModelGeometry.kvCacheBytes(contextTokens: contextLimit)
    }
}
