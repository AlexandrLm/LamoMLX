import Foundation

nonisolated struct MemorySearchDiagnostics: Equatable, Sendable {
    var query: String
    var mode: MemoryEmbeddingMode
    var keywordCandidates: Int
    var vectorCandidates: Int
    var selected: Int
    var duration: TimeInterval
    var createdAt: Date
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
    private(set) var lastDiagnostics: MemorySearchDiagnostics?

    init(store: MemoryStore, router: MemoryEmbeddingRouter) {
        self.store = store
        self.router = router
    }

    func search(
        query: String,
        limit: Int = 8,
        now: Date = Date(),
        primaryReady: Bool,
        primaryModelID: String
    ) async -> MemorySearchResponse {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2, limit > 0 else {
            return emptyResponse(query: cleaned, mode: .keywordOnly, now: now)
        }
        let started = Date()

        do {
            let factHits = try await store.searchFTS(cleaned, limit: 200, now: now)
            let chunkHits = try await store.searchChunksFTS(cleaned, limit: 200)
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
            if selection != nil {
                for item in try await store.activeMemories(limit: 5_000, now: now) {
                    factsByID[item.id] = item
                }
                for chunk in try await store.chunks(limit: 5_000) {
                    chunksByID[chunk.id] = chunk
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
        now: Date,
        limit: Int
    ) async -> [MemorySearchResult] {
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
}
