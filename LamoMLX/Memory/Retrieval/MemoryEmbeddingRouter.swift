import Foundation

/// One semantic channel selected for a query. Vectors from different
/// providers, models or dimensions are never mixed.
nonisolated enum MemoryEmbeddingMode: String, Equatable, Sendable {
    case embeddingGemma
    case naturalLanguage
    case keywordOnly
    case unavailable
}

nonisolated struct MemorySemanticSelection: Sendable {
    var mode: MemoryEmbeddingMode
    var queryVector: [Float]
    var factVectors: [UUID: [Float]]
    var chunkVectors: [UUID: [Float]]
}

/// Chooses and executes exactly one semantic channel.
///
/// EmbeddingGemma wins only when its checkpoint is downloaded and the model is
/// already loaded. NaturalLanguage is a fallback for an absent checkpoint, not
/// for an unloaded one. When neither channel has a usable active space the
/// caller keeps FTS5 results alone.
@MainActor
final class MemoryEmbeddingRouter {
    private let embedding: MemoryEmbeddingService
    private let naturalLanguage: NaturalLanguageEmbedder
    private let cache: MemoryEmbeddingCache
    /// Eval runs disable the NL fallback so a machine with installed system
    /// assets still measures the same keyword-only path everywhere.
    private let allowNaturalLanguage: Bool

    init(
        embedding: MemoryEmbeddingService,
        naturalLanguage: NaturalLanguageEmbedder,
        cache: MemoryEmbeddingCache,
        allowNaturalLanguage: Bool = true
    ) {
        self.embedding = embedding
        self.naturalLanguage = naturalLanguage
        self.cache = cache
        self.allowNaturalLanguage = allowNaturalLanguage
    }

    func selection(
        for query: String,
        store: MemoryStore,
        primaryReady: Bool,
        primaryModelID: String
    ) async -> MemorySemanticSelection? {
        if MemoryEmbeddingService.isDownloaded(modelID: primaryModelID) {
            guard primaryReady else { return nil }
            return await primarySelection(
                for: query, store: store, modelID: primaryModelID)
        }
        guard allowNaturalLanguage else { return nil }
        return await naturalLanguageSelection(
            for: query, store: store, primaryModelID: primaryModelID)
    }

    private func primarySelection(
        for query: String,
        store: MemoryStore,
        modelID: String
    ) async -> MemorySemanticSelection? {
        guard let space = try? await store.activeSpace(
            for: .embeddingGemma,
            modelID: modelID,
            dim: MemorySettings.embeddingDimension),
            let queryVector = try? await cachedQueryVector(
                query, space: space, kind: .embeddingGemma)
        else { return nil }
        let facts = (try? await store.activeEmbeddings(space: space)) ?? [:]
        let chunks = (try? await store.activeChunkEmbeddings(space: space)) ?? [:]
        return MemorySemanticSelection(
            mode: .embeddingGemma,
            queryVector: queryVector,
            factVectors: facts,
            chunkVectors: chunks)
    }

    private func naturalLanguageSelection(
        for query: String,
        store: MemoryStore,
        primaryModelID: String
    ) async -> MemorySemanticSelection? {
        guard !MemoryEmbeddingService.isDownloaded(modelID: primaryModelID),
            let language = NaturalLanguageEmbedder.language(for: query),
            let model = NaturalLanguageEmbedder.model(for: language),
            let space = try? await store.activeSpace(
                for: .naturalLanguage,
                modelID: model.id,
                dim: model.dimension,
                version: NaturalLanguageEmbedder.spaceVersion)
        else { return nil }

        let key = MemoryEmbeddingCache.key(
            provider: .naturalLanguage, modelID: space.modelID,
            dim: space.dim, version: space.version,
            kind: .query, text: query)
        let rawVector: [Float]
        if let cached = cache.value(for: key) {
            rawVector = cached
        } else {
            let embeddings = await naturalLanguage.embed([query])
            guard let embedding = embeddings.first ?? nil,
                embedding.model.id == space.modelID
            else { return nil }
            rawVector = embedding.vector
            cache.insert(rawVector, for: key)
        }

        let facts = (try? await store.activeEmbeddings(space: space)) ?? [:]
        let chunks = (try? await store.activeChunkEmbeddings(space: space)) ?? [:]
        return await Self.centeredSelection(
            rawVector: rawVector, facts: facts, chunks: chunks)
    }

    private func cachedQueryVector(
        _ query: String,
        space: MemoryEmbeddingSpace,
        kind: MemoryEmbeddingProviderID
    ) async throws -> [Float] {
        let key = MemoryEmbeddingCache.key(
            provider: kind, modelID: space.modelID, dim: space.dim,
            version: space.version, kind: .query, text: query)
        if let cached = cache.value(for: key) { return cached }
        let vectors = try await embedding.embed(
            [query], as: .query, dimension: space.dim)
        guard let vector = vectors.first else {
            throw MemoryError.invalidEmbedding("empty query embedding")
        }
        cache.insert(vector, for: key)
        return vector
    }

    /// Mean-pooled contextual vectors are strongly anisotropic: unrelated
    /// sentences sit around 0.95 cosine. Subtracting the space centroid is what
    /// makes the shared relevance floor meaningful.
    nonisolated private static func centeredSelection(
        rawVector: [Float],
        facts: [UUID: [Float]],
        chunks: [UUID: [Float]]
    ) async -> MemorySemanticSelection? {
        let all = Array(facts.values) + Array(chunks.values)
        guard all.count >= 8, let centroid = MemoryVectorCodec.centroid(all),
            let queryVector = MemoryVectorCodec.centered(rawVector, centroid: centroid)
        else { return nil }
        return MemorySemanticSelection(
            mode: .naturalLanguage,
            queryVector: queryVector,
            factVectors: facts.compactMapValues {
                MemoryVectorCodec.centered($0, centroid: centroid)
            },
            chunkVectors: chunks.compactMapValues {
                MemoryVectorCodec.centered($0, centroid: centroid)
            })
    }
}
