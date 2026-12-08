import Foundation

nonisolated struct MemorySearchDiagnostics: Equatable, Sendable {
    var query: String
    var mode: MemoryEmbeddingMode
    var keywordCandidates: Int
    var vectorCandidates: Int
    var selected: Int
    var duration: TimeInterval
    var createdAt: Date
    /// Filled by `MemoryController` when the result stayed lexical.
    var keywordReason: MemoryKeywordReason? = nil
}

nonisolated struct MemorySearchResponse: Sendable {
    var results: [MemorySearchResult]
    var diagnostics: MemorySearchDiagnostics
}

/// The only read path over the passive archive. It unions keyword hits with
/// candidates from one semantic space, ranks them, and records why the result
/// looked the way it did. It never mutates the prompt.
@MainActor
final class MemoryRetriever {
    private let store: MemoryStore
    private let router: MemoryEmbeddingRouter
    private let metrics: MemoryMetrics?
    private(set) var lastDiagnostics: MemorySearchDiagnostics?

    init(
        store: MemoryStore,
        router: MemoryEmbeddingRouter,
        metrics: MemoryMetrics? = nil
    ) {
        self.store = store
        self.router = router
        self.metrics = metrics
    }

    func search(
        query: String,
        limit: Int = 8,
        now: Date = Date(),
        primaryReady: Bool,
        primaryModelID: String,
        useFTS2: Bool? = nil,
        useRankingV2: Bool? = nil,
        rankingConfig: MemoryRankingConfig = MemoryRankingConfig()
    ) async -> MemorySearchResponse {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = MemoryFTS.matchQueries(for: cleaned)
        // No informative token means no MATCH expression. Skip the database
        // and embedding work entirely; the caller records an empty search.
        guard limit > 0, !matches.strict.isEmpty else {
            return emptyResponse(query: cleaned, mode: .keywordOnly, now: now)
        }
        let started = Date()
        let flags = MemoryFeatureFlags.current
        let useV2 = useFTS2 ?? flags.ftsV2Read
        let useNewRanking = useRankingV2 ?? flags.retrievalV2

        do {
            let (factHits, relaxedFacts) = try await store.searchFTS(
                matches: matches, limit: 200, now: now, useFTS2: useV2)
            let (chunkHits, relaxedChunks) = try await store.searchChunksFTS(
                matches: matches, limit: 200, useFTS2: useV2)
            if relaxedFacts || relaxedChunks {
                await metrics?.inc("retrieval.fts.pass2")
            }
            var keywordFacts: [UUID: Double] = [:]
            for hit in factHits {
                keywordFacts[hit.memory.id] = min(
                    keywordFacts[hit.memory.id] ?? .greatestFiniteMagnitude,
                    hit.rawBM25)
            }
            var keywordChunks: [UUID: Double] = [:]
            for hit in chunkHits {
                keywordChunks[hit.chunk.id] = min(
                    keywordChunks[hit.chunk.id] ?? .greatestFiniteMagnitude,
                    hit.rawBM25)
            }
            var factsByID: [UUID: MemoryItem] = [:]
            for hit in factHits { factsByID[hit.memory.id] = hit.memory }
            var chunksByID: [UUID: ConversationChunk] = [:]
            for hit in chunkHits { chunksByID[hit.chunk.id] = hit.chunk }

            let selection = await router.selection(
                for: cleaned,
                store: store,
                primaryReady: primaryReady,
                primaryModelID: primaryModelID)
            if let selection {
                let candidateCap = max(200, limit * 16)
                let missingFactIDs = await Self.topSemanticIDs(
                    queryVector: selection.queryVector,
                    vectors: selection.factVectors,
                    excluding: Set(factsByID.keys),
                    limit: candidateCap)
                if !missingFactIDs.isEmpty {
                    for item in try await store.activeMemories(ids: missingFactIDs, now: now) {
                        factsByID[item.id] = item
                    }
                }
                let missingChunkIDs = await Self.topSemanticIDs(
                    queryVector: selection.queryVector,
                    vectors: selection.chunkVectors,
                    excluding: Set(chunksByID.keys),
                    limit: candidateCap)
                if !missingChunkIDs.isEmpty {
                    for chunk in try await store.chunks(ids: missingChunkIDs) {
                        chunksByID[chunk.id] = chunk
                    }
                }
            }

            let selected = await Self.rank(
                facts: factsByID,
                chunks: chunksByID,
                keywordFacts: keywordFacts,
                keywordChunks: keywordChunks,
                factVectors: selection?.factVectors ?? [:],
                chunkVectors: selection?.chunkVectors ?? [:],
                queryVector: selection?.queryVector,
                queryStems: useNewRanking ? MemoryTextTokens.informativeStems(cleaned) : [],
                useRankingV2: useNewRanking,
                config: rankingConfig,
                now: now,
                limit: limit)
            let accessed = selected.filter { $0.kind == .fact }.map(\.id)
            if !accessed.isEmpty {
                try? await store.markAccessed(accessed)
            }

            let diagnostics = MemorySearchDiagnostics(
                query: cleaned,
                mode: selection?.mode ?? .keywordOnly,
                keywordCandidates: factHits.count + chunkHits.count,
                vectorCandidates: selection.map {
                    $0.factVectors.count + $0.chunkVectors.count
                } ?? 0,
                selected: selected.count,
                duration: Date().timeIntervalSince(started),
                createdAt: now)
            lastDiagnostics = diagnostics
            return MemorySearchResponse(results: selected, diagnostics: diagnostics)
        } catch {
            let response = emptyResponse(query: cleaned, mode: .keywordOnly, now: now)
            lastDiagnostics = response.diagnostics
            return response
        }
    }

    private func emptyResponse(
        query: String,
        mode: MemoryEmbeddingMode,
        now: Date
    ) -> MemorySearchResponse {
        let diagnostics = MemorySearchDiagnostics(
            query: query,
            mode: mode,
            keywordCandidates: 0,
            vectorCandidates: 0,
            selected: 0,
            duration: 0,
            createdAt: now)
        lastDiagnostics = diagnostics
        return MemorySearchResponse(results: [], diagnostics: diagnostics)
    }

    /// Picks the highest-cosine candidate IDs off the main actor so search only
    /// decodes full text/JSON rows for top semantic candidates instead of 5,000.
    nonisolated private static func topSemanticIDs(
        queryVector: [Float],
        vectors: [UUID: [Float]],
        excluding existing: Set<UUID>,
        limit: Int
    ) async -> [UUID] {
        guard limit > 0, !vectors.isEmpty else { return [] }
        var scored: [(id: UUID, cosine: Float)] = []
        scored.reserveCapacity(vectors.count)
        for (id, vector) in vectors where !existing.contains(id) {
            guard vector.count == queryVector.count else { continue }
            let cosine = MemoryVectorCodec.cosine(queryVector, vector)
            guard cosine.isFinite else { continue }
            scored.append((id, cosine))
        }
        guard scored.count > limit else {
            return scored.map(\.id)
        }
        scored.sort {
            $0.cosine == $1.cosine
                ? $0.id.uuidString < $1.id.uuidString
                : $0.cosine > $1.cosine
        }
        return scored.prefix(limit).map(\.id)
    }

    /// Merges keyword and vector candidates into one ranked list.
    /// `nonisolated async` on purpose: the cosine loop walks every available
    /// vector and must run on the cooperative pool, not on the main actor.
    nonisolated private static func rank(
        facts: [UUID: MemoryItem],
        chunks: [UUID: ConversationChunk],
        keywordFacts: [UUID: Double],
        keywordChunks: [UUID: Double],
        factVectors: [UUID: [Float]],
        chunkVectors: [UUID: [Float]],
        queryVector: [Float]?,
        queryStems: Set<String>,
        useRankingV2: Bool,
        config: MemoryRankingConfig,
        now: Date,
        limit: Int
    ) async -> [MemorySearchResult] {
        if useRankingV2 {
            return rankV2(
                facts: facts,
                chunks: chunks,
                keywordFacts: keywordFacts,
                keywordChunks: keywordChunks,
                factVectors: factVectors,
                chunkVectors: chunkVectors,
                queryVector: queryVector,
                queryStems: queryStems,
                config: config,
                now: now,
                limit: limit)
        }

        func score(id: UUID, rawKeyword: Double?, vectors: [UUID: [Float]]) -> Double {
            guard let queryVector, let vector = vectors[id],
                queryVector.count == vector.count
            else {
                return MemorySearchRanking.score(semantic: nil, keyword: rawKeyword)
            }
            return MemorySearchRanking.score(
                semantic: MemoryVectorCodec.cosine(queryVector, vector),
                keyword: rawKeyword)
        }

        var results: [MemorySearchResult] = []
        results.reserveCapacity(facts.count + chunks.count)
        for item in facts.values {
            let value = score(
                id: item.id,
                rawKeyword: keywordFacts[item.id],
                vectors: factVectors)
            let adjusted = MemorySearchRanking.adjust(
                value,
                importance: item.importance,
                ageDays: now.timeIntervalSince(item.updatedAt) / 86_400,
                halfLife: item.kind == .episodic ? 30 : 180)
            guard adjusted > 0 else { continue }
            results.append(
                MemorySearchResult(
                    id: item.id,
                    kind: .fact,
                    text: item.text,
                    createdAt: item.updatedAt,
                    conversationID: item.conversationID,
                    score: adjusted))
        }
        for chunk in chunks.values {
            let value = score(
                id: chunk.id,
                rawKeyword: keywordChunks[chunk.id],
                vectors: chunkVectors)
            let adjusted = MemorySearchRanking.adjust(
                value,
                ageDays: now.timeIntervalSince(chunk.createdAt) / 86_400,
                halfLife: 180)
            guard adjusted > 0 else { continue }
            results.append(
                MemorySearchResult(
                    id: chunk.id,
                    kind: .conversation,
                    text: chunk.text,
                    createdAt: chunk.createdAt,
                    conversationID: chunk.conversationID,
                    score: adjusted))
        }
        return MemorySearchRanking.diversify(results, limit: limit)
    }

    /// v2 path: fuse the lexical and semantic orders, then keep only candidates
    /// that cover enough of the query. A search may legitimately return
    /// nothing; a small model handles absence better than a plausible-looking
    /// irrelevant memory.
    nonisolated private static func rankV2(
        facts: [UUID: MemoryItem],
        chunks: [UUID: ConversationChunk],
        keywordFacts: [UUID: Double],
        keywordChunks: [UUID: Double],
        factVectors: [UUID: [Float]],
        chunkVectors: [UUID: [Float]],
        queryVector: [Float]?,
        queryStems: Set<String>,
        config: MemoryRankingConfig,
        now: Date,
        limit: Int
    ) -> [MemorySearchResult] {
        func fuse(
            ids: [UUID],
            keyword: [UUID: Double],
            vectors: [UUID: [Float]]
        ) -> [UUID: Double] {
            let lexical = ids
                .filter { keyword[$0] != nil }
                .sorted {
                    let left = keyword[$0] ?? .greatestFiniteMagnitude
                    let right = keyword[$1] ?? .greatestFiniteMagnitude
                    return left == right ? $0.uuidString < $1.uuidString : left < right
                }
            var rankings: [[UUID]] = [lexical]
            if let queryVector {
                let semantic = ids
                    .compactMap { id -> (UUID, Float)? in
                        guard let vector = vectors[id],
                            vector.count == queryVector.count
                        else { return nil }
                        return (id, MemoryVectorCodec.cosine(queryVector, vector))
                    }
                    .sorted {
                        $0.1 == $1.1 ? $0.0.uuidString < $1.0.uuidString : $0.1 > $1.1
                    }
                    .map(\.0)
                rankings.append(semantic)
            }
            return MemoryRRF.fuse(rankings, k: config.rrfK)
        }

        func cosine(_ id: UUID, in vectors: [UUID: [Float]]) -> Float? {
            guard let queryVector, let vector = vectors[id],
                vector.count == queryVector.count
            else { return nil }
            return MemoryVectorCodec.cosine(queryVector, vector)
        }

        func accepts(text: String, similarity: Float?) -> Bool {
            if let similarity, similarity >= config.cosineThreshold {
                return true
            }
            return MemoryTextTokens.coverage(of: queryStems, in: text) >= config.lexCoverThreshold
        }

        var results: [MemorySearchResult] = []
        let factScores = fuse(
            ids: Array(facts.keys), keyword: keywordFacts, vectors: factVectors)
        for (id, fused) in factScores {
            guard let item = facts[id] else { continue }
            let similarity = cosine(id, in: factVectors)
            guard accepts(text: item.text, similarity: similarity) else { continue }
            let adjusted = MemorySearchRanking.adjust(
                fused,
                importance: item.importance,
                ageDays: now.timeIntervalSince(item.updatedAt) / 86_400,
                halfLife: item.kind == .episodic ? 30 : 180)
            results.append(
                MemorySearchResult(
                    id: item.id,
                    kind: .fact,
                    text: item.text,
                    createdAt: item.updatedAt,
                    conversationID: item.conversationID,
                    score: adjusted))
        }

        let chunkScores = fuse(
            ids: Array(chunks.keys), keyword: keywordChunks, vectors: chunkVectors)
        for (id, fused) in chunkScores {
            guard let chunk = chunks[id] else { continue }
            let similarity = cosine(id, in: chunkVectors)
            guard accepts(text: chunk.text, similarity: similarity) else { continue }
            let adjusted = MemorySearchRanking.adjust(
                fused,
                ageDays: now.timeIntervalSince(chunk.createdAt) / 86_400,
                halfLife: 180)
            results.append(
                MemorySearchResult(
                    id: chunk.id,
                    kind: .conversation,
                    text: chunk.text,
                    createdAt: chunk.createdAt,
                    conversationID: chunk.conversationID,
                    score: adjusted))
        }
        return MemorySearchRanking.diversify(results, limit: limit)
    }
}
