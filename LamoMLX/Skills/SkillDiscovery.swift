import Foundation

/// Small indirection over the shared embedder so discovery can be tested
/// without loading MLX and so the live path can only load, never download.
nonisolated struct SkillEmbeddingClient: Sendable {
    var isDownloaded: @Sendable (_ modelID: String) -> Bool
    var load: @Sendable (_ modelID: String) async throws -> Void
    var embed:
        @Sendable (
            _ texts: [String],
            _ kind: MemoryEmbeddingKind,
            _ dimension: Int
        ) async throws -> [[Float]]

    static let live = SkillEmbeddingClient(
        isDownloaded: { modelID in
            MemoryEmbeddingModel.isDownloaded(modelID: modelID)
        },
        load: { modelID in
            try await MemoryEmbeddingService.shared.loadIfNeeded(modelID: modelID)
        },
        embed: { texts, kind, dimension in
            try await MemoryEmbeddingService.shared.embed(
                texts, as: kind, dimension: dimension)
        }
    )
}

/// Local skill search. Semantic ranking uses the already-downloaded
/// EmbeddingGemma 2 checkpoint regardless of the memory master switch; it
/// never downloads weights. A deterministic keyword ranking is used when the
/// model is missing, unloaded or fails.
actor SkillDiscovery {
    private let catalog: [SkillDefinition]
    private let embedding: SkillEmbeddingClient
    private let modelID: String
    private let dimension: Int
    private var documentVectors: [String: [Float]]?

    init(
        catalog: [SkillDefinition] = SkillCatalog.builtIn,
        embedding: SkillEmbeddingClient = .live,
        modelID: String = MemoryEmbeddingModel.repositoryID,
        dimension: Int = MemoryEmbeddingModel.fullDimension
    ) {
        self.catalog = catalog
        self.embedding = embedding
        self.modelID = modelID
        self.dimension = dimension
    }

    var allMetadata: [SkillMetadata] {
        catalog.map(\.metadata)
    }

    func search(query rawQuery: String, limit: Int = 3) async -> [SkillMatch] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return [] }
        let cappedLimit = min(max(limit, 1), 5)

        if let semantic = await semanticMatches(query: query, limit: cappedLimit),
            !semantic.isEmpty
        {
            return semantic
        }
        return keywordMatches(query: query, limit: cappedLimit)
    }

    func definition(id: String) -> SkillDefinition? {
        let cleaned = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return catalog.first {
            $0.metadata.id.caseInsensitiveCompare(cleaned) == .orderedSame
                || $0.metadata.name.caseInsensitiveCompare(cleaned) == .orderedSame
        }
    }

    private func semanticMatches(
        query: String,
        limit: Int
    ) async -> [SkillMatch]? {
        guard embedding.isDownloaded(modelID) else { return nil }
        do {
            guard let documents = try await documentEmbeddings() else {
                return nil
            }
            try await embedding.load(modelID)
            let queryVectors = try await embedding.embed(
                [query], .query, dimension)
            guard let queryVector = queryVectors.first,
                queryVector.count == dimension
            else { return nil }

            let matches: [SkillMatch] = catalog.compactMap { skill in
                guard let vector = documents[skill.id],
                    vector.count == dimension
                else { return nil }
                let cosine = Double(
                    MemoryVectorCodec.cosine(queryVector, vector))
                guard cosine.isFinite else { return nil }
                return SkillMatch(skill: skill.metadata, score: cosine)
            }
            guard !matches.isEmpty else { return nil }
            return Array(matches.sorted(by: Self.ranked).prefix(limit))
        } catch {
            return nil
        }
    }

    private func documentEmbeddings() async throws -> [String: [Float]]? {
        if let documentVectors { return documentVectors }
        try await embedding.load(modelID)
        let vectors = try await embedding.embed(
            catalog.map(\.metadata.searchText),
            .document,
            dimension)
        guard vectors.count == catalog.count else { return nil }

        var byID: [String: [Float]] = [:]
        for (skill, vector) in zip(catalog, vectors) {
            guard vector.count == dimension else { return nil }
            byID[skill.id] = vector
        }
        documentVectors = byID
        return byID
    }

    private func keywordMatches(query: String, limit: Int) -> [SkillMatch] {
        let normalized = query.lowercased()
        let tokens = Self.tokens(in: normalized)
        guard !tokens.isEmpty else { return [] }

        let matches: [SkillMatch] = catalog.compactMap { skill in
            let metadata = skill.metadata
            let name = metadata.name.lowercased()
            let summary = metadata.summary.lowercased()
            let tags = metadata.tags.map { $0.lowercased() }
            var score = 0.0

            if name.contains(normalized) || summary.contains(normalized) {
                score += 5
            }
            for token in tokens {
                if name.contains(token) { score += 3 }
                if summary.contains(token) { score += 1 }
                if tags.contains(where: { $0.contains(token) }) { score += 2 }
            }
            guard score > 0 else { return nil }
            return SkillMatch(skill: metadata, score: score)
        }

        return Array(matches.sorted(by: Self.ranked).prefix(limit))
    }

    private static func tokens(in text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= 2 }
    }

    private static func ranked(_ left: SkillMatch, _ right: SkillMatch) -> Bool {
        if left.score != right.score { return left.score > right.score }
        if left.skill.name != right.skill.name {
            return left.skill.name < right.skill.name
        }
        return left.skill.id < right.skill.id
    }
}
