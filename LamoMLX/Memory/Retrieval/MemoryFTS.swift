import Foundation

/// Builds a safe FTS5 MATCH expression. Every user token is quoted, so FTS
/// operators (`NEAR`, `*`, `-`, `:`) can never change the query shape.
nonisolated enum MemoryFTS {
    static func matchQuery(for text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let rawTokens = folded.split { character in
            !character.isLetter && !character.isNumber
        }
        var seen = Set<String>()
        var tokens: [String] = []
        for token in rawTokens {
            let value = String(token)
            guard value.count >= 2 || value.unicodeScalars.contains(where: { $0.value > 0x2E80 })
            else { continue }
            guard value.count <= 64, seen.insert(value).inserted else { continue }
            tokens.append(value)
            if tokens.count == 12 { break }
        }
        guard !tokens.isEmpty else { return "" }
        return tokens.map { token in
            let escaped = token.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\"*"
        }.joined(separator: " OR ")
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

        for result in results.sorted(by: { $0.score > $1.score }) {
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
