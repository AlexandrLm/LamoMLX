import Foundation

/// What one answer took: time, tokens and how much of the prompt was already
/// in the cache. Saved with the message, so the numbers outlive the session.
nonisolated struct AnswerMetrics: Equatable, Sendable {
    /// Where the time of an answer went.
    enum Phase: CaseIterable, Sendable {
        /// The model reads the prompt.
        case reading
        case reasoning
        case writing
        /// Tools, checks of a mini app, summaries: time without the model.
        case other
    }

    /// The model that answered. Nil in chats older than the metrics: only the
    /// number of tokens is known there.
    var modelID: String?
    /// Generations behind the answer; every tool call starts a new one.
    var steps = 0
    var generatedTokens = 0
    var generationSeconds = 0.0
    /// Prompt tokens the model had to read; the rest came from the cache.
    var promptTokens = 0
    var cachedPromptTokens = 0
    var promptSeconds = 0.0
    var reasoningSeconds = 0.0
    /// From Send to the first sign of an answer.
    var firstOutputSeconds: Double?
    /// From Send to the end.
    var totalSeconds = 0.0
    /// Passes that checked drafts, and the tokens they produced.
    var draftPasses = 0
    var draftedTokens = 0
    /// The engine reports a generation when it ends. One that was stopped is
    /// counted by its text.
    var isEstimated = false

    /// Decode speed over the whole answer, not over its last step.
    var tokensPerSecond: Double? {
        guard generatedTokens > 0, generationSeconds > 0 else { return nil }
        return Double(generatedTokens) / generationSeconds
    }

    /// Nil when the prompt was too short to say anything about the device.
    var promptTokensPerSecond: Double? {
        guard promptTokens >= 64, promptSeconds > 0.05 else { return nil }
        return Double(promptTokens) / promptSeconds
    }

    /// Share of the prompt that did not have to be read again.
    var cachedShare: Double? {
        let total = promptTokens + cachedPromptTokens
        return total > 0 ? Double(cachedPromptTokens) / Double(total) : nil
    }

    var draftTokensPerPass: Double? {
        draftPasses > 0 ? Double(draftedTokens) / Double(draftPasses) : nil
    }

    /// The phases add up to `totalSeconds`.
    func seconds(in phase: Phase) -> Double {
        let reasoning = min(reasoningSeconds, generationSeconds)
        return switch phase {
        case .reading: promptSeconds
        case .reasoning: reasoning
        case .writing: generationSeconds - reasoning
        case .other: max(0, totalSeconds - promptSeconds - generationSeconds)
        }
    }

    mutating func add(_ info: InferenceInfo) {
        steps += 1
        generatedTokens += info.generatedTokens
        generationSeconds += info.writingSeconds
        promptTokens += info.promptTokens
        cachedPromptTokens += info.cachedPromptTokens
        promptSeconds += info.promptSeconds
        if let draft = info.draft {
            draftPasses += draft.passes
            draftedTokens += draft.tokens
        }
    }

    /// One answer written in two goes: it was cut off and then continued.
    func continued(by next: AnswerMetrics) -> AnswerMetrics {
        // An old answer has tokens but no time, which would double the speed.
        guard generationSeconds > 0 else { return next }
        var sum = self
        sum.modelID = next.modelID ?? modelID
        sum.steps += next.steps
        sum.generatedTokens += next.generatedTokens
        sum.generationSeconds += next.generationSeconds
        sum.promptTokens += next.promptTokens
        sum.cachedPromptTokens += next.cachedPromptTokens
        sum.promptSeconds += next.promptSeconds
        sum.reasoningSeconds += next.reasoningSeconds
        sum.firstOutputSeconds = firstOutputSeconds ?? next.firstOutputSeconds
        sum.totalSeconds += next.totalSeconds
        sum.draftPasses += next.draftPasses
        sum.draftedTokens += next.draftedTokens
        sum.isEstimated = isEstimated || next.isEstimated
        return sum
    }
}

extension AnswerMetrics: Codable {
    private enum CodingKeys: String, CodingKey {
        case modelID, steps, generatedTokens, generationSeconds, promptTokens
        case cachedPromptTokens, promptSeconds, reasoningSeconds, firstOutputSeconds
        case totalSeconds, draftPasses, draftedTokens, isEstimated
    }

    /// A missing number is a zero: a chat must open whatever version wrote it.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func int(_ key: CodingKeys) throws -> Int {
            try values.decodeIfPresent(Int.self, forKey: key) ?? 0
        }
        func double(_ key: CodingKeys) throws -> Double {
            try values.decodeIfPresent(Double.self, forKey: key) ?? 0
        }
        self.init(
            modelID: try values.decodeIfPresent(String.self, forKey: .modelID),
            steps: try int(.steps),
            generatedTokens: try int(.generatedTokens),
            generationSeconds: try double(.generationSeconds),
            promptTokens: try int(.promptTokens),
            cachedPromptTokens: try int(.cachedPromptTokens),
            promptSeconds: try double(.promptSeconds),
            reasoningSeconds: try double(.reasoningSeconds),
            firstOutputSeconds: try values.decodeIfPresent(
                Double.self, forKey: .firstOutputSeconds),
            totalSeconds: try double(.totalSeconds),
            draftPasses: try int(.draftPasses),
            draftedTokens: try int(.draftedTokens),
            isEstimated: try values.decodeIfPresent(Bool.self, forKey: .isEstimated) ?? false)
    }
}
