import Foundation

/// Adds up the metrics of an answer while it streams.
///
/// The engine reports a generation only when it ends by itself. The text after
/// the last report — of an answer that is still running, was stopped, or was
/// cut short by the agent — is counted by its length and marked as an estimate.
nonisolated struct AnswerMeter: Equatable, Sendable {
    /// Tokens per character of ordinary text: 0.27–0.34 for Russian, English
    /// and code with the tokenizers of LFM3 and Qwen.
    static let typicalTokensPerCharacter = 0.3

    private var metrics: AnswerMetrics
    private let startedAt: TimeInterval
    private let tokensPerCharacter: Double

    /// The generation the engine has not reported yet.
    private var openCharacters = 0
    private var openSince: TimeInterval?
    private var lastChunkAt: TimeInterval = 0
    private var reasoningSince: TimeInterval?

    /// The model has everything it needs and has not written anything yet: it
    /// is reading. The engine tells how long that took only at the end.
    private var readsSince: TimeInterval?

    init(
        modelID: String, startedAt: TimeInterval,
        tokensPerCharacter: Double = AnswerMeter.typicalTokensPerCharacter
    ) {
        metrics = AnswerMetrics(modelID: modelID)
        self.startedAt = startedAt
        self.tokensPerCharacter = tokensPerCharacter
        readsSince = startedAt
    }

    mutating func observe(_ event: InferenceEvent, at time: TimeInterval) {
        switch event {
        case .reasoning(let chunk):
            if reasoningSince == nil { reasoningSince = time }
            write(chunk, at: time)
        case .text(let chunk):
            endReasoning(at: time)
            write(chunk, at: time)
        case .tool(let activity):
            endReasoning(at: time)
            noteOutput(at: time)
            readsSince = activity.state == .running ? nil : time
        case .info(let info):
            endReasoning(at: time)
            metrics.add(info)
            openCharacters = 0
            openSince = nil
            readsSince = nil
        case .restartText:
            endReasoning(at: time)
            closeUnreported()
            readsSince = time
        }
    }

    /// The numbers so far, as if the answer ended at `time`.
    func reading(at time: TimeInterval) -> AnswerMetrics {
        var copy = self
        copy.endReasoning(at: copy.lastChunkAt)
        copy.closeUnreported()
        if openSince == nil, let readsSince {
            copy.metrics.promptSeconds += max(0, time - readsSince)
        }
        copy.metrics.totalSeconds = max(0, time - startedAt)
        return copy.metrics
    }

    // MARK: - Parts

    private mutating func write(_ chunk: String, at time: TimeInterval) {
        noteOutput(at: time)
        if openSince == nil { openSince = time }
        openCharacters += chunk.count
        lastChunkAt = time
    }

    private mutating func noteOutput(at time: TimeInterval) {
        if metrics.firstOutputSeconds == nil {
            metrics.firstOutputSeconds = max(0, time - startedAt)
        }
    }

    private mutating func endReasoning(at time: TimeInterval) {
        guard let start = reasoningSince else { return }
        metrics.reasoningSeconds += max(0, time - start)
        reasoningSince = nil
    }

    /// Text that came in one piece was not generated piece by piece: it is the
    /// rest of a filter or an answer shown again.
    private mutating func closeUnreported() {
        defer {
            openCharacters = 0
            openSince = nil
        }
        guard let start = openSince, lastChunkAt > start, openCharacters > 0 else { return }
        metrics.steps += 1
        if let readsSince { metrics.promptSeconds += max(0, start - readsSince) }
        metrics.generatedTokens += max(
            1, Int((Double(openCharacters) * tokensPerCharacter).rounded()))
        metrics.generationSeconds += lastChunkAt - start
        metrics.isEstimated = true
    }
}

extension AnswerMeter {
    /// How this model has been cutting the text of this chat. An answer with
    /// tools is no example: their calls are tokens without visible text.
    static func tokensPerCharacter(in messages: [ChatMessage], modelID: String) -> Double {
        for message in messages.reversed() {
            guard let metrics = message.metrics, metrics.modelID == modelID,
                !metrics.isEstimated, message.toolActivities.isEmpty
            else { continue }
            let characters = message.textCharacterCount + message.reasoning.count
            guard characters >= 200, metrics.generatedTokens > 0 else { continue }
            return min(max(Double(metrics.generatedTokens) / Double(characters), 0.15), 1)
        }
        return typicalTokensPerCharacter
    }
}
