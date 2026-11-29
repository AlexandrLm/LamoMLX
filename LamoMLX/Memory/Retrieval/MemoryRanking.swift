import Foundation

/// Thresholds for experimental ranking. The Phase 1 sweep selected 0.6
/// for false positives, but its recall kept this ranking opt-in.
nonisolated struct MemoryRankingConfig: Sendable, Equatable {
    var rrfK = 60
    var lexCoverThreshold = 0.6
    var cosineThreshold: Float = 0.30
}

/// Reciprocal rank fusion. `k` dampens the contribution of low ranks; a
/// candidate missing from one list simply gets no points from it.
nonisolated enum MemoryRRF {
    static func fuse(_ rankings: [[UUID]], k: Int) -> [UUID: Double] {
        var scores: [UUID: Double] = [:]
        for ranking in rankings {
            for (index, id) in ranking.enumerated() {
                scores[id, default: 0] += 1 / Double(k + index + 1)
            }
        }
        return scores
    }
}

/// Stems of the words that carry retrieval signal. Used to measure how much of
/// the query a candidate actually covers, which is what lets the v2 path say
/// "nothing matches" instead of returning the least bad row.
nonisolated enum MemoryTextTokens {
    static func words(in text: String) -> [Substring] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    }

    static func isCJK(_ token: some StringProtocol) -> Bool {
        token.unicodeScalars.contains { $0.value > 0x2E80 }
    }

    static func isInformative(_ token: Substring) -> Bool {
        (token.count >= 2 || isCJK(token)) && token.count <= 64
            && !MemoryStopwords.isStopword(String(token))
    }

    static func stem(_ token: Substring) -> String {
        let word = token.precomposedStringWithCanonicalMapping.lowercased()
        if word.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) {
            // Diacritic folding turns Russian й into и before stemming.
            return RussianStemmer.stem(word)
        }
        return word.folding(options: [.diacriticInsensitive], locale: nil)
    }

    static func informativeStems(_ text: String) -> Set<String> {
        Set(words(in: text).filter(isInformative).map(stem))
    }

    static func coverage(of queryStems: Set<String>, in text: String) -> Double {
        guard !queryStems.isEmpty else { return 0 }
        let matches = informativeStems(text).intersection(queryStems).count
        return Double(matches) / Double(queryStems.count)
    }
}
