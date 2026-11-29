import Foundation

nonisolated struct MemoryExtractionOutcome: Sendable {
    var candidates: [MemoryExtractionCandidate]
    /// Candidates discarded because their quote came from an assistant reply
    /// (or from nowhere). Recorded as `extraction.drop.quote`.
    var droppedQuotes: Int
}

/// Runs one utility completion on the already-loaded LFM3 and turns the output
/// into validated candidates. It never touches the primary chat session.
nonisolated struct MemoryExtractor {
    let engine: any InferenceEngineProtocol

    func extract(from messages: [ChatMessage]) async throws -> MemoryExtractionOutcome {
        let input = MemoryExtractionPrompt.prepare(messages)
        guard !input.userMessages.isEmpty else {
            return MemoryExtractionOutcome(candidates: [], droppedQuotes: 0)
        }
        let output = try await engine.complete(
            prompt: MemoryExtractionPrompt.prompt(for: input.transcript),
            maxTokens: MemoryExtraction.maxTokens)
        let parsed = MemoryExtractionParser.parse(output)
        let sources = input.userMessages.map { message in
            (
                id: message.id,
                text: message.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            )
        }
        let candidates = parsed.compactMap { candidate -> MemoryExtractionCandidate? in
            guard let source = sources.first(where: { $0.text.contains(candidate.quote) })
            else { return nil }
            var grounded = candidate
            grounded.sourceMessageID = source.id
            return grounded
        }

        return MemoryExtractionOutcome(
            candidates: candidates, droppedQuotes: parsed.count - candidates.count)
    }
}
import Foundation

nonisolated enum MemoryDeduplicationDecision: Equatable, Sendable {
    case insert
    case insertNeedsReview
    case merge(existingID: UUID)
    case supersede(existingID: UUID)
}

/// Pure decision table for exact, semantic and structured duplicates. The
/// controller supplies cosine values from the active primary space only.
nonisolated enum MemoryConsolidator {
    static let mergeThreshold: Float = 0.92
    static let reviewThreshold: Float = 0.85

    static func decide(
        candidate: MemoryItem,
        exact: MemoryItem?,
        structured: MemoryItem?,
        closest: (id: UUID, cosine: Float)?
    ) -> MemoryDeduplicationDecision {
        if let exact, exact.status == .active {
            return .merge(existingID: exact.id)
        }
        if let structured, structured.status == .active {
            let candidateConfidence = candidate.confidence
            if candidateConfidence >= structured.confidence {
                return .supersede(existingID: structured.id)
            }
            return .insertNeedsReview
        }
        // Two events with similar wording are still different events. Vector
        // consolidation applies only to semantic facts.
        if candidate.kind == .semantic, let closest {
            if closest.cosine >= mergeThreshold {
                return .merge(existingID: closest.id)
            }
            if closest.cosine >= reviewThreshold {
                return .insertNeedsReview
            }
        }
        return .insert
    }

    static func mergedText(_ existing: MemoryItem, _ candidate: MemoryItem) -> String {
        candidate.text.count > existing.text.count ? candidate.text : existing.text
    }

    static func mergedTags(_ existing: MemoryItem, _ candidate: MemoryItem) -> [String] {
        var tags = existing.tags
        for tag in candidate.tags where !tags.contains(tag) {
            tags.append(tag)
        }
        return tags
    }
}
