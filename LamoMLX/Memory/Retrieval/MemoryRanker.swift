import Foundation

nonisolated enum MemoryRetrievalMode: Sendable {
    case embeddingGemma
    case naturalLanguage
    case keywordOnly
}

nonisolated struct RankedMemory: Equatable, Sendable {
    var memory: MemoryItem
    var score: Double
    var semantic: Double
}

/// Weighted hybrid ranking. The weights are a baseline, not a claim of tuned
/// relevance; `MemoryRankerTests` fix the ordering properties (pinned wins ties,
/// stale/expired entries never rank).
nonisolated struct MemoryRanker {
    var minimumScore = 0.35
    var mmrLambda = 0.7
    var maxResults = 8

    func rank(
        query: String,
        memories: [MemoryItem],
        vectors: [UUID: [Float]],
        queryVector: [Float]?,
        keywordScores: [UUID: Double],
        mode: MemoryRetrievalMode,
        now: Date = Date()
    ) -> [RankedMemory] {
        let scored = memories.compactMap { memory -> RankedMemory? in
            guard memory.status == .active, !memory.isExpired else { return nil }

            var semantic: Double = 0
            if let queryVector, let vector = vectors[memory.id],
                queryVector.count == vector.count
            {
                semantic = Double(max(0, MemoryVectorCodec.cosine(queryVector, vector)))
            }

            let rawKeyword = max(0, -(keywordScores[memory.id] ?? 0))
            let keyword = rawKeyword / (1 + rawKeyword)
            let halfLife: Double = memory.kind == .episodic ? 30 : 180
            let ageDays = max(0, now.timeIntervalSince(memory.updatedAt) / 86_400)
            let recency = exp(-ageDays / halfLife)
            let prior = 0.6 * memory.importance + 0.4 * memory.confidence

            let score: Double
            switch mode {
            case .embeddingGemma:
                score =
                    0.55 * semantic + 0.20 * keyword + 0.15 * prior + 0.10 * recency
            case .naturalLanguage:
                score =
                    0.35 * semantic + 0.35 * keyword + 0.20 * prior + 0.10 * recency
            case .keywordOnly:
                score = 0.55 * keyword + 0.30 * prior + 0.15 * recency
            }

            var adjusted = score
            if memory.userPinned { adjusted += 0.15 }
            if memory.needsReview { adjusted -= 0.10 }
            guard adjusted >= minimumScore else { return nil }
            return RankedMemory(memory: memory, score: adjusted, semantic: semantic)
        }
        .sorted { $0.score > $1.score }

        // MMR is quadratic in the candidate count. Sixty-four relevant entries
        // are more than the eight-slot block can use and keep retrieval inside
        // the 300 ms deadline on a phone.
        let pool = Array(scored.prefix(64))
        return mmr(
            pool,
            query: query,
            vectors: vectors,
            limit: maxResults)
    }

    /// Maximal Marginal Relevance keeps five near-identical paraphrases from
    /// consuming the whole block. Without vectors it falls back to token overlap.
    private func mmr(
        _ candidates: [RankedMemory],
        query: String,
        vectors: [UUID: [Float]],
        limit: Int
    ) -> [RankedMemory] {
        guard candidates.count > limit else { return Array(candidates.prefix(limit)) }
        var remaining = candidates
        var selected: [RankedMemory] = []
        selected.reserveCapacity(limit)

        while selected.count < limit, !remaining.isEmpty {
            var bestIndex = 0
            var bestValue = -Double.infinity
            for (index, candidate) in remaining.enumerated() {
                let redundancy = selected.map { existing -> Double in
                    if let left = vectors[candidate.memory.id],
                        let right = vectors[existing.memory.id],
                        left.count == right.count
                    {
                        return Double(max(0, MemoryVectorCodec.cosine(left, right)))
                    }
                    return MemoryFTS.similarity(
                        candidate.memory.normalizedText,
                        existing.memory.normalizedText)
                }.max() ?? 0
                let value = mmrLambda * candidate.score - (1 - mmrLambda) * redundancy
                if value > bestValue {
                    bestValue = value
                    bestIndex = index
                }
            }
            selected.append(remaining.remove(at: bestIndex))
        }
        _ = query
        return selected
    }
}
