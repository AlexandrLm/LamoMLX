import Foundation

/// Builds a safe FTS5 MATCH expression. Every user token is quoted, so FTS
/// operators (`NEAR`, `*`, `-`, `:`) can never change the query shape.
nonisolated enum MemoryFTS {
    static func matchQuery(for text: String) -> String {
        expression(tokens(for: text), joinedBy: " OR ")
    }

    /// Strict pass requires every token (a conjunctive match favours a document
    /// that contains all the rare words); relaxed keeps the old OR expression
    /// as the recall-oriented fallback.
    static func matchQueries(for text: String) -> (strict: String, relaxed: String) {
        let all = tokens(for: text)
        guard !all.isEmpty else { return ("", "") }
        let best = Array(all.sorted { $0.count > $1.count }.prefix(4))
        return (
            expression(best, joinedBy: " AND "),
            expression(all, joinedBy: " OR "))
    }

    private static func tokens(for text: String) -> [String] {
        let rawTokens = MemoryTextTokens.words(in: text)
        var seen = Set<String>()
        var tokens: [String] = []
        for token in rawTokens where MemoryTextTokens.isInformative(token) {
            let value = token.precomposedStringWithCanonicalMapping.lowercased()
            guard seen.insert(value).inserted else { continue }
            tokens.append(value)
            if tokens.count == 12 { break }
        }
        return tokens
    }

    private static func expression(_ tokens: [String], joinedBy separator: String) -> String {
        guard !tokens.isEmpty else { return "" }
        return tokens.map { token in
            let escaped = token.replacingOccurrences(of: "\"", with: "\"\"")
            // Two-letter words are mostly prepositions and names of places;
            // a prefix on them matches too much ("на" -> "название").
            let isCJK = MemoryTextTokens.isCJK(token)
            let suffix = isCJK || token.count >= 3 ? "*" : ""
            return "\"\(escaped)\"\(suffix)"
        }.joined(separator: separator)
    }

    static func search<Hit>(
        _ matches: (strict: String, relaxed: String),
        limit: Int,
        id: (Hit) -> UUID,
        fetch: (String) throws -> [Hit]
    ) rethrows -> (hits: [Hit], usedRelaxed: Bool) {
        guard limit > 0, !matches.strict.isEmpty else { return ([], false) }
        var hits = try fetch(matches.strict)
        guard hits.count < min(3, limit), matches.relaxed != matches.strict else {
            return (hits, false)
        }
        var seen = Set(hits.map(id))
        for hit in try fetch(matches.relaxed) where seen.insert(id(hit)).inserted {
            hits.append(hit)
            if hits.count == limit { break }
        }
        return (hits, true)
    }
}

/// Final ranking rules for the memory tool. Kept outside `MemoryController` so
/// the relevance floor and result diversity can be tested without SQLite or an
/// embedding model.
nonisolated enum MemorySearchRanking {
    /// EmbeddingGemma gives small positive cosine values even to unrelated text.
    /// Anything below this floor is treated as noise unless FTS also matched.
    /// Calibrate against real pairs before lowering it.
    static let minimumSemanticSimilarity: Float = 0.30

    static let semanticWeight = 0.65
    static let keywordWeight = 0.35

    static func keywordScore(rawBM25: Double?) -> Double {
        let value = max(0, -(rawBM25 ?? 0))
        return value / (1 + value)
    }

    /// A weak semantic match must not create a result on its own, but a real
    /// FTS hit survives even when the vectors disagree.
    static func score(semantic: Float?, keyword rawKeyword: Double?) -> Double {
        let keyword = keywordScore(rawBM25: rawKeyword)
        guard let semantic else { return keyword }
        let similarity = Double(max(0, semantic))
        guard similarity >= Double(minimumSemanticSimilarity) else {
            return keyword
        }
        return semanticWeight * similarity + keywordWeight * keyword
    }

    /// Relevance stays dominant; importance and freshness only break close
    /// calls. Without this prior a stale high-importance fact could lose to a
    /// fresh but marginal keyword hit.
    static func adjust(
        _ score: Double,
        importance: Double? = nil,
        ageDays: Double,
        halfLife: Double
    ) -> Double {
        guard score > 0 else { return 0 }
        let importanceValue = min(max(importance ?? 0.5, 0), 1)
        let freshness = exp(-max(0, ageDays) / max(1, halfLife))
        let importanceBoost = 1 + 0.08 * (2 * importanceValue - 1)
        return score * importanceBoost * (1 + 0.04 * freshness)
    }

    /// Drops exact duplicate text and lets one conversation contribute at most
    /// `perConversation` excerpts, so a single long chat cannot fill the tool's
    /// five slots.
    static func diversify(
        _ results: [MemorySearchResult],
        limit: Int,
        perConversation: Int = 2
    ) -> [MemorySearchResult] {
        guard limit > 0 else { return [] }
        var seenText = Set<String>()
        var selectedTexts: [String] = []
        var seenConversations: [UUID: Int] = [:]
        var selected: [MemorySearchResult] = []
        selected.reserveCapacity(min(limit, results.count))

        let ranked = results.sorted { left, right in
            if left.score != right.score { return left.score > right.score }
            if left.createdAt != right.createdAt { return left.createdAt > right.createdAt }
            return left.id.uuidString < right.id.uuidString
        }
        for result in ranked {
            let text = MemoryTextNormalizer.normalize(result.text)
            guard !seenText.contains(text) else { continue }

            // A fact is often a quote copied out of a dialogue chunk. Drop one
            // of them when one normalized text contains the other; short
            // strings are left alone because containment would be meaningless.
            if text.count >= 24,
                selectedTexts.contains(where: {
                    $0.count >= 24 && ($0.contains(text) || text.contains($0))
                })
            {
                continue
            }

            if result.kind == .conversation, let conversationID = result.conversationID {
                let count = seenConversations[conversationID, default: 0]
                guard count < max(1, perConversation) else { continue }
                seenConversations[conversationID] = count + 1
            }

            seenText.insert(text)
            selectedTexts.append(text)
            selected.append(result)
            if selected.count == limit { break }
        }
        return selected
    }
}
