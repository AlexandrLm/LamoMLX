import Foundation

/// Scores query–passage pairs. Implemented by the cross-encoder service; the
/// retriever works without one.
nonisolated protocol PassageReranking: Sendable {
    /// Relevance in 0...1, one per passage, in input order.
    func scores(query: String, passages: [String]) async throws -> [Double]
}

/// Result of one retrieval: ranked candidates and whether the sources seem to
/// contain an answer at all.
nonisolated struct RetrievalResult: Sendable {
    var candidates: [RetrievedChunk]
    /// False when nothing passed the relevance gate: the app says "not in the
    /// sources" without asking the model.
    var isAnswerable: Bool
    var usedVectors: Bool
    var usedReranker: Bool
    /// What the gate looked at, for the eval.
    var signals = RelevanceSignals()
    /// How the reranker changed the order, for the eval.
    var scores: [Int64: PassageScore] = [:]
}

nonisolated struct PassageScore: Sendable, Equatable {
    /// Fusion, coverage and cosine.
    var search: Double
    var rerank: Double?
}

/// BM25 and vector search, fused with RRF, reranked when a cross-encoder is
/// available, and gated by a relevance threshold.
nonisolated struct HybridRetriever: Sendable {
    let database: NotebookDatabase
    let vectorIndex: NotebookVectorIndex
    let embedder: NotebookEmbedder
    let reranker: (any PassageReranking)?
    var gate = RelevanceGate.standard
    /// Off only in the eval, to measure full-text search alone.
    var usesVectors = true

    static let ftsLimit = 40
    static let vectorLimit = 40
    static let fusedLimit = 30
    /// `--notebook-eval`: 0.4–0.6 puts the evidence in the top three for
    /// 108–109 questions of 112, 0.75 for 105, the reranker alone for 92.
    static let rerankWeight = 0.5

    /// `cited` are the passages of the previous answer: "а сколько из них
    /// инженеров?" is most often answered right where that answer came from.
    func retrieve(
        _ query: NotebookQuery, sourceIDs: [UUID], cited: [Int64] = [],
        rerankLimit: Int = RerankerService.maxCandidates
    ) async -> RetrievalResult {
        guard !sourceIDs.isEmpty else {
            return RetrievalResult(
                candidates: [], isAnswerable: false, usedVectors: false, usedReranker: false)
        }

        var rankings: [[Int64]] = []
        var cosines: [Int64: (value: Float, provider: EmbeddingSpace.Provider)] = [:]

        for text in query.searchTexts {
            let expression = NotebookQuery.ftsExpression(for: text)
            if !expression.isEmpty,
                let hits = database.attempt({
                    try $0.searchFullText(
                        match: expression, sourceIDs: sourceIDs, limit: Self.ftsLimit)
                }),
                !hits.isEmpty
            {
                rankings.append(hits.map(\.id))
            }
        }
        if query.isFollowUp, !cited.isEmpty { rankings.append(cited) }
        let rarity = wordRarity(query, sourceIDs: sourceIDs)

        var usedVectors = false
        if usesVectors, let spaces = database.attempt({ try $0.spaces(sourceIDs: sourceIDs, ownerKind: "chunk") }) {
            for entry in spaces {
                for text in query.searchTexts {
                    guard
                        let vector = try? await embedder.embedQuery(text, in: entry.space),
                        let hits = try? await vectorIndex.search(
                            query: vector, sourceIDs: entry.sourceIDs, spaceID: entry.id,
                            dim: entry.space.dimension, limit: Self.vectorLimit),
                        !hits.isEmpty
                    else { continue }
                    usedVectors = true
                    var ranking: [Int64] = []
                    for hit in hits {
                        guard let id = Int64(hit.ownerID) else { continue }
                        ranking.append(id)
                        if (cosines[id]?.value ?? -1) < hit.score {
                            cosines[id] = (hit.score, entry.space.provider)
                        }
                    }
                    rankings.append(ranking)
                }
            }
        }

        let fused = RankFusion.fuse(rankings)
        let ordered = fused.sorted { $0.value > $1.value }.prefix(Self.fusedLimit).map(\.key)
        guard let fetched = database.attempt({ try $0.fetchChunks(ids: Array(ordered)) }), !fetched.isEmpty else {
            return RetrievalResult(
                candidates: [], isAnswerable: false, usedVectors: usedVectors,
                usedReranker: false)
        }

        let maxFused = fused.values.max() ?? 1
        var candidates: [RetrievedChunk] = ordered.compactMap { id in
            guard var chunk = fetched[id] else { return nil }
            let haystack =
                chunk.chunk.text + " " + chunk.chunk.headingPath + " " + chunk.sourceTitle
            chunk.coverage = query.coverage(in: haystack)
            let fusion = (fused[id] ?? 0) / maxFused
            let cosine = Double(cosines[id]?.value ?? 0)
            chunk.score =
                0.6 * fusion + 0.25 * query.coverage(in: haystack, weights: rarity)
                + 0.15 * max(0, cosine)
            return chunk
        }

        var scores = Dictionary(
            candidates.map { ($0.id, PassageScore(search: $0.score)) },
            uniquingKeysWith: { first, _ in first })
        var usedReranker = false
        var rerankScores: [Int64: Double] = [:]
        if let reranker, !candidates.isEmpty {
            let slice = Array(candidates.prefix(rerankLimit))
            let passages = slice.map { chunk in
                (chunk.chunk.headingPath.isEmpty ? "" : chunk.chunk.headingPath + "\n")
                    + chunk.chunk.text
            }
            // A follow-up ("А где её офис?") means nothing without the
            // question before it, and every passage would score near zero.
            if let relevance = try? await reranker.scores(
                query: query.searchText, passages: passages),
                relevance.count == slice.count
            {
                usedReranker = true
                for (chunk, score) in zip(slice, relevance) {
                    rerankScores[chunk.id] = score
                    scores[chunk.id]?.rerank = score
                }
                candidates = candidates.map { chunk in
                    var copy = chunk
                    if let score = rerankScores[chunk.id] {
                        copy.score =
                            Self.rerankWeight * score + (1 - Self.rerankWeight) * copy.score
                    } else {
                        copy.score *= 0.5
                    }
                    return copy
                }
            }
        }
        candidates.sort { $0.score > $1.score }

        func best(_ provider: EmbeddingSpace.Provider) -> Double? {
            cosines.values.filter { $0.provider == provider }.map { Double($0.value) }.max()
        }
        let signals = RelevanceSignals(
            gemmaCosine: best(.gemma), systemCosine: best(.naturalLanguage),
            coverage: candidates.map(\.coverage).max() ?? 0, rerank: rerankScores.values.max(),
            hasStems: !query.stems.isEmpty, hasCandidates: !candidates.isEmpty)
        return RetrievalResult(
            candidates: candidates, isAnswerable: gate.passes(signals), usedVectors: usedVectors,
            usedReranker: usedReranker, signals: signals, scores: scores)
    }

    /// A word found in one passage says more than a word found in half of
    /// them: "пеня" in "Какая пеня по договору аренды?".
    private func wordRarity(
        _ query: NotebookQuery, sourceIDs: [UUID]
    ) -> [String: Double] {
        let words = NotebookQuery.words(
            in: query.searchText + "\n" + (query.translation ?? ""))
        guard
            let counts = database.attempt({
                try $0.passageCounts(of: words, sourceIDs: sourceIDs)
            }),
            let total = database.attempt({ try $0.passageCount(sourceIDs: sourceIDs) }), total > 0
        else { return [:] }
        var weights: [String: Double] = [:]
        for word in words {
            let count = Double(counts[word] ?? 0)
            weights[TextTokens.stem(Substring(word))] = log(1 + Double(total) / (count + 0.5))
        }
        return weights
    }
}

// MARK: - Context assembly

/// A numbered passage as the model sees it: one or more adjacent chunks of
/// the same section.
nonisolated struct NotebookPassage: Sendable, Identifiable, Equatable {
    var number: Int
    var chunks: [RetrievedChunk]
    var score: Double

    var id: Int { number }
    var sourceID: UUID { chunks[0].sourceID }
    var sourceTitle: String { chunks[0].sourceTitle }
    var text: String { chunks.map(\.chunk.text).joined(separator: "\n\n") }
    var tokens: Int { chunks.reduce(0) { $0 + $1.chunk.tokens } }
    var page: Int? { chunks.compactMap(\.chunk.pageFrom).min() }
    var pages: [Int] {
        Array(Set(chunks.flatMap { chunk -> [Int] in
            guard let from = chunk.chunk.pageFrom else { return [] }
            return Array(from...(chunk.chunk.pageTo ?? from))
        })).sorted()
    }
    var headingPath: String { chunks[0].chunk.headingPath }
    var label: String { chunks[0].label }
    var boxes: [PageBox] { chunks.flatMap(\.chunk.boxes) }
    var hasTable: Bool { chunks.contains { $0.chunk.kind == .table } }
}

nonisolated enum ContextAssembler {
    /// Picks passages for the model within `tokenBudget` and `maxPassages`,
    /// merging neighbours and expanding the best hit when budget is left.
    ///
    /// `coversStems`: a comparison or a list needs several places at once. A
    /// passage that brings words of the question the picked ones do not have,
    /// or another source, goes before one more passage about the same thing.
    static func assemble(
        candidates: [RetrievedChunk],
        maxPassages: Int,
        tokenBudget: Int,
        order: NotebookModelProfile.PassageOrder,
        database: NotebookDatabase?,
        expandsBest: Int = 1,
        coversStems stems: Set<String> = []
    ) -> [NotebookPassage] {
        guard !candidates.isEmpty, maxPassages > 0, tokenBudget > 0 else { return [] }
        let best = candidates[0].score
        // Drop the long tail: a passage far below the best one is noise that
        // small models happily quote.
        let relevant = candidates.filter { $0.score >= best * 0.35 }

        var picked: [RetrievedChunk] = []
        var used = 0
        var perSource: [UUID: Int] = [:]
        let distinctSources = Set(relevant.prefix(maxPassages * 2).map(\.sourceID)).count
        // Keep room for other sources while they have relevant passages.
        let sourceLimit = distinctSources > 1 ? max(3, maxPassages - 2) : maxPassages

        var waiting = relevant
        var missing = stems
        while picked.count < maxPassages, !waiting.isEmpty {
            var next = 0
            if !stems.isEmpty {
                func gain(_ chunk: RetrievedChunk) -> Double {
                    let new = TextTokens.coverage(
                        of: missing, in: chunk.chunk.text + " " + chunk.chunk.headingPath)
                    return chunk.score + 0.2 * new * best
                        + (perSource[chunk.sourceID] == nil ? 0.15 * best : 0)
                }
                next = waiting.indices.max { gain(waiting[$0]) < gain(waiting[$1]) } ?? 0
            }
            let candidate = waiting.remove(at: next)
            let tokens = candidate.chunk.tokens
            if used + tokens > tokenBudget { continue }
            if perSource[candidate.sourceID, default: 0] >= sourceLimit { continue }
            picked.append(candidate)
            used += tokens
            perSource[candidate.sourceID, default: 0] += 1
            missing.subtract(
                TextTokens.informativeStems(
                    candidate.chunk.text + " " + candidate.chunk.headingPath))
        }

        // Expand the best passages with their section neighbours when the
        // budget allows: an answer often continues in the next paragraph.
        if let database {
            for top in Array(picked.prefix(expandsBest)) {
                guard used < tokenBudget * 6 / 10,
                    let siblings = database.attempt({
                        try $0.fetchChunks(
                            sourceID: top.sourceID, sectionOrdinal: top.chunk.sectionOrdinal)
                    })
                else { break }
                let pickedIDs = Set(picked.map(\.id))
                for sibling in siblings
                where abs(sibling.chunk.ordinal - top.chunk.ordinal) == 1
                    && !pickedIDs.contains(sibling.id)
                {
                    guard used + sibling.chunk.tokens <= tokenBudget else { continue }
                    var copy = sibling
                    copy.score = top.score * 0.9
                    picked.append(copy)
                    used += sibling.chunk.tokens
                }
            }
        }

        // Merge chunks that follow each other in the same section.
        let grouped = Dictionary(grouping: picked) { "\($0.sourceID)#\($0.chunk.sectionOrdinal)" }
        var passages: [NotebookPassage] = []
        for (_, group) in grouped {
            let sorted = group.sorted { $0.chunk.ordinal < $1.chunk.ordinal }
            var run: [RetrievedChunk] = []
            for chunk in sorted {
                if let last = run.last, chunk.chunk.ordinal != last.chunk.ordinal + 1 {
                    passages.append(
                        NotebookPassage(number: 0, chunks: run, score: run.map(\.score).max() ?? 0))
                    run = []
                }
                run.append(chunk)
            }
            if !run.isEmpty {
                passages.append(
                    NotebookPassage(number: 0, chunks: run, score: run.map(\.score).max() ?? 0))
            }
        }

        switch order {
        case .documentOrder:
            let sourceOrder = Dictionary(
                candidates.map(\.sourceID).enumerated().map { ($1, $0) },
                uniquingKeysWith: { first, _ in first })
            passages.sort {
                let lhs = sourceOrder[$0.sourceID] ?? 0
                let rhs = sourceOrder[$1.sourceID] ?? 0
                if lhs != rhs { return lhs < rhs }
                return $0.chunks[0].chunk.ordinal < $1.chunks[0].chunk.ordinal
            }
        case .bestLast:
            passages.sort { $0.score < $1.score }
        }
        for index in passages.indices { passages[index].number = index + 1 }
        return passages
    }
}
