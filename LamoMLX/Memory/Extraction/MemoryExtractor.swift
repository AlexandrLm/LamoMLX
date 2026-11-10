import Foundation

/// Runs one utility completion on the already-loaded LFM3 and turns the output
/// into validated candidates. It never touches the primary chat session.
nonisolated struct MemoryExtractor {
    let engine: any InferenceEngineProtocol

    func extract(from messages: [ChatMessage]) async throws -> [MemoryExtractionCandidate] {
        let relevant = messages.filter { message in
            !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard relevant.contains(where: { $0.role == .user }) else { return [] }
        let output = try await engine.complete(
            prompt: MemoryExtractionPrompt.prompt(for: relevant),
            maxTokens: MemoryExtraction.maxTokens)
        let parsed = MemoryExtractionParser.parse(output)
        return parsed.filter { candidate in
            // Automatic extraction never stores sensitive categories, even
            // when the model ignored the instruction.
            guard !MemoryPrivacyFilter.isSensitive(candidate.text) else { return false }
            guard !MemoryPrivacyFilter.isSensitive(candidate.quote) else { return false }
            // The quote must exist in the turn it claims to summarize. Compare
            // normalized text so punctuation and whitespace differences do not
            // reject a genuine quote.
            let quote = MemoryTextNormalizer.normalize(candidate.quote)
            guard !quote.isEmpty else { return false }
            return relevant.contains { message in
                MemoryTextNormalizer.normalize(message.text).contains(quote)
            }
        }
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
