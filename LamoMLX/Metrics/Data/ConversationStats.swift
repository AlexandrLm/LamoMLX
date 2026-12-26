import Foundation

/// Figures of the open chat, gathered in one pass over the transcript.
nonisolated struct ConversationStats: Equatable, Sendable {
    /// More answers than the chart has columns for.
    static let recentSpeedLimit = 40

    private(set) var messageCount = 0
    private(set) var generatedTokens = 0
    private(set) var toolCallCount = 0
    /// Time from every question to the end of its answer.
    private(set) var answerSeconds = 0.0
    /// Decode speeds of the newest answers, oldest first.
    private(set) var recentSpeeds: [Double] = []
    private(set) var averageSpeed: Double?
    /// The newest finished answer that has numbers.
    private(set) var lastAnswer: AnswerMetrics?
    private(set) var lastStopReason: InferenceInfo.StopReason?

    init(messages: [ChatMessage] = []) {
        messageCount = messages.count
        var speeds: [Double] = []
        for message in messages {
            toolCallCount += message.toolActivities.count
            guard message.role == .assistant, !message.isStreaming,
                let metrics = message.metrics
            else { continue }
            generatedTokens += metrics.generatedTokens
            answerSeconds += metrics.totalSeconds
            lastAnswer = metrics
            lastStopReason = message.stopReason
            if let speed = metrics.tokensPerSecond { speeds.append(speed) }
        }
        recentSpeeds = Array(speeds.suffix(Self.recentSpeedLimit))
        averageSpeed = speeds.isEmpty ? nil : speeds.reduce(0, +) / Double(speeds.count)
    }
}
