import Foundation

/// How fast a model has been answering on this device, out of the saved chats.
nonisolated struct ModelSpeed: Equatable, Identifiable, Sendable {
    /// Recent answers only: the app and the system get faster and slower.
    static let sampleSize = 20
    /// A couple of words say nothing about the speed.
    static let minimumTokens = 20

    let id: String
    let tokensPerSecond: Double
    let firstOutputSeconds: Double?
    /// Answers the figures are based on.
    let answers: Int

    /// Fastest first. Medians, so one answer on a hot phone does not count for
    /// more than the others.
    static func measured(in conversations: [StoredConversation]) -> [ModelSpeed] {
        var samples: [String: [AnswerMetrics]] = [:]
        for conversation in conversations.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            for message in conversation.messages.reversed() {
                guard let metrics = message.metrics, let id = metrics.modelID,
                    !metrics.isEstimated, metrics.generatedTokens >= minimumTokens,
                    metrics.tokensPerSecond != nil,
                    samples[id, default: []].count < sampleSize
                else { continue }
                samples[id, default: []].append(metrics)
            }
        }
        return samples.compactMap { id, answers in
            guard let speed = median(answers.compactMap(\.tokensPerSecond)) else { return nil }
            return ModelSpeed(
                id: id, tokensPerSecond: speed,
                firstOutputSeconds: median(answers.compactMap(\.firstOutputSeconds)),
                answers: answers.count)
        }
        .sorted { ($0.tokensPerSecond, $1.id) > ($1.tokensPerSecond, $0.id) }
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
