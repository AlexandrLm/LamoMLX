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

/// Local skill search over a fixed catalog. Ranking is hybrid: a semantic
/// channel uses the already-downloaded EmbeddingGemma 2 checkpoint, and a
/// deterministic keyword channel works when the model is missing, unloaded or
/// fails. Weak semantic matches never create a result on their own; an exact
/// id or name always ranks first.
actor SkillDiscovery {
    static let maximumResults = 5
    static let minimumQueryLength = 2
    /// The same calibration point as memory search: unrelated text still gets
    /// small positive cosine values, so anything below this floor is noise.
    static let minimumSemanticSimilarity = MemorySearchRanking.minimumSemanticSimilarity

    private let catalog: [SkillDefinition]
    private let embedding: SkillEmbeddingClient
    private let modelID: String
    private let dimension: Int
    private var documentVectors: [String: [Float]]?
    private var documentTask: Task<[String: [Float]]?, Never>?
    private var documentTaskToken: UUID?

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

    /// Returns at most `limit` (1...5) skills. A query shorter than two
    /// characters or made only of stop words returns nothing.
    func search(query rawQuery: String, limit: Int = 3) async -> [SkillMatch] {
        let query = Self.normalized(rawQuery)
        guard query.count >= Self.minimumQueryLength else { return [] }
        let tokens = Self.meaningfulTokens(in: query)
        guard !tokens.isEmpty else { return [] }

        let cappedLimit = min(max(limit, 1), Self.maximumResults)
        let keywordScores = keywordScores(for: query, tokens: tokens)
        let exactID = exactMatchID(for: query)

        if let semantic = await semanticMatches(
            query: query,
            keywordScores: keywordScores,
            exactID: exactID
        ) {
            return Array(semantic.prefix(cappedLimit))
        }
        return keywordMatches(scores: keywordScores, exactID: exactID, limit: cappedLimit)
    }

    /// Full instructions are available only through this explicit lookup, not
    /// through search results.
    func definition(id rawID: String) -> SkillDefinition? {
        let id = Self.normalized(rawID)
        guard !id.isEmpty else { return nil }
        return catalog.first {
            Self.normalized($0.metadata.id) == id
                || Self.normalized($0.metadata.name) == id
        }
    }

    // MARK: - Semantic channel

    private func semanticMatches(
        query: String,
        keywordScores: [String: Double],
        exactID: String?
    ) async -> [SkillMatch]? {
        guard embedding.isDownloaded(modelID) else { return nil }
        guard let documents = await documentEmbeddings() else { return nil }

        do {
            // The embedder may have been unloaded since the document cache was
            // built, so make sure the container is ready before the query.
            try await embedding.load(modelID)
            let queryVectors = try await embedding.embed(
                [query], .query, dimension)
            guard let queryVector = queryVectors.first,
                queryVector.count == dimension
            else { return nil }

            let floor = Double(Self.minimumSemanticSimilarity)
            var candidates: [SkillMatch] = []
            candidates.reserveCapacity(catalog.count)

            for skill in catalog {
                guard let vector = documents[skill.id],
                    vector.count == dimension
                else { continue }
                let cosine = Double(MemoryVectorCodec.cosine(queryVector, vector))
                guard cosine.isFinite else { continue }

                let semantic = cosine >= floor ? (cosine - floor) / (1 - floor) : 0
                let keyword = keywordScores[skill.id] ?? 0
                guard semantic > 0 || keyword > 0 else { continue }

                let keywordConfidence = keyword / (keyword + 4)
                let score =
                    MemorySearchRanking.semanticWeight * semantic
                    + MemorySearchRanking.keywordWeight * keywordConfidence
                candidates.append(
                    SkillMatch(
                        skill: skill.metadata,
                        score: score,
                        source: Self.source(
                            id: skill.id,
                            exactID: exactID,
                            semantic: semantic > 0,
                            keyword: keyword > 0
                        )
                    )
                )
            }

            guard !candidates.isEmpty else { return nil }
            candidates.sort { ranked($0, $1, exactID: exactID) }
            return candidates
        } catch {
            return nil
        }
    }

    /// Single-flight document embeddings: concurrent searches share one embed
    /// call, and a failure is not cached, so the next search can retry.
    private func documentEmbeddings() async -> [String: [Float]]? {
        if let documentVectors { return documentVectors }
        if let documentTask { return await documentTask.value }

        let catalog = self.catalog
        let embedding = self.embedding
        let modelID = self.modelID
        let dimension = self.dimension
        let token = UUID()
        let task = Task<[String: [Float]]?, Never> {
            do {
                try await embedding.load(modelID)
                let vectors = try await embedding.embed(
                    catalog.map(\.metadata.searchText), .document, dimension)
                guard vectors.count == catalog.count else { return nil }

                var byID: [String: [Float]] = [:]
                byID.reserveCapacity(catalog.count)
                for (skill, vector) in zip(catalog, vectors) {
                    guard vector.count == dimension else { return nil }
                    byID[skill.id] = vector
                }
                return byID
            } catch {
                return nil
            }
        }
        documentTask = task
        documentTaskToken = token

        let result = await task.value
        // Another waiter may have started a newer task while this one was
        // finishing; only the owner of the current token clears it.
        if documentTaskToken == token {
            documentTask = nil
            documentTaskToken = nil
        }
        if let result {
            documentVectors = result
        }
        return result
    }

    private static func source(
        id: String,
        exactID: String?,
        semantic: Bool,
        keyword: Bool
    ) -> SkillMatchSource {
        if id == exactID { return .exact }
        if semantic && keyword { return .hybrid }
        if semantic { return .semantic }
        return .keyword
    }

    // MARK: - Keyword channel

    private func keywordScores(
        for query: String,
        tokens: [String]
    ) -> [String: Double] {
        var scores: [String: Double] = [:]
        scores.reserveCapacity(catalog.count)

        for skill in catalog {
            let metadata = skill.metadata
            let name = Self.normalized(metadata.name)
            let summary = Self.normalized(metadata.summary)
            let nameTokens = Set(Self.tokens(in: name))
            let summaryTokens = Set(Self.tokens(in: summary))
            let tagTokens = Set(
                metadata.tags.flatMap { Self.tokens(in: Self.normalized($0)) })

            var score = 0.0
            if query.count >= 3 {
                if name == query || Self.normalized(metadata.id) == query {
                    score += 20
                } else if name.contains(query) {
                    score += 8
                } else if summary.contains(query) {
                    score += 4
                }
            }

            for token in tokens {
                score += Self.tokenScore(
                    token, in: nameTokens, exact: 3, related: 2)
                score += Self.tokenScore(
                    token, in: tagTokens, exact: 2.5, related: 1.5)
                score += Self.tokenScore(
                    token, in: summaryTokens, exact: 1, related: 0.5)
            }

            if score > 0 {
                scores[metadata.id] = score
            }
        }
        return scores
    }

    private func keywordMatches(
        scores: [String: Double],
        exactID: String?,
        limit: Int
    ) -> [SkillMatch] {
        var matches = catalog.compactMap { skill -> SkillMatch? in
            guard let score = scores[skill.id] else { return nil }
            return SkillMatch(
                skill: skill.metadata,
                score: score,
                source: skill.id == exactID ? .exact : .keyword)
        }
        matches.sort { ranked($0, $1, exactID: exactID) }
        return Array(matches.prefix(limit))
    }

    private func exactMatchID(for query: String) -> String? {
        catalog.first {
            Self.normalized($0.metadata.id) == query
                || Self.normalized($0.metadata.name) == query
        }?.id
    }

    private func ranked(
        _ left: SkillMatch,
        _ right: SkillMatch,
        exactID: String?
    ) -> Bool {
        let leftExact = left.skill.id == exactID
        let rightExact = right.skill.id == exactID
        if leftExact != rightExact { return leftExact }
        if left.score != right.score { return left.score > right.score }
        if left.skill.name != right.skill.name {
            return left.skill.name < right.skill.name
        }
        return left.skill.id < right.skill.id
    }

    // MARK: - Text rules

    private static func normalized(_ text: String) -> String {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .replacingOccurrences(of: "ё", with: "е")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func tokens(in text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func meaningfulTokens(in text: String) -> [String] {
        var seen = Set<String>()
        return tokens(in: text).filter {
            $0.count >= 2 && !stopWords.contains($0) && seen.insert($0).inserted
        }
    }

    private static func tokenScore(
        _ token: String,
        in field: Set<String>,
        exact: Double,
        related: Double
    ) -> Double {
        if field.contains(token) { return exact }
        if field.contains(where: { isRelated(token, $0) }) { return related }
        return 0
    }

    /// Cheap language-agnostic stemming plus a common-prefix fallback covers
    /// Russian inflection ("кода" → "код") and English derivation
    /// ("planning" → "plan") without shipping a full stemmer.
    private static func isRelated(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        let left = stem(lhs)
        let right = stem(rhs)
        if left == right { return true }

        let shorter = min(left.count, right.count)
        guard shorter >= 4 else { return false }
        let common = commonPrefixLength(left, right)
        return common >= 4 && Double(common) / Double(shorter) >= 0.7
    }

    private static func stem(_ token: String) -> String {
        for suffix in suffixes where token.hasSuffix(suffix) {
            let candidate = String(token.dropLast(suffix.count))
            if candidate.count >= 3 { return candidate }
        }
        return token
    }

    private static func commonPrefixLength(_ lhs: String, _ rhs: String) -> Int {
        zip(lhs, rhs).prefix { $0 == $1 }.count
    }

    private static let suffixes: [String] = {
        let raw = [
            "ировать", "овать", "аться", "иться", "ations", "ation", "tions",
            "tion", "ments", "ment", "ings", "ing", "ness", "ers", "ies",
            "ied", "er", "ed", "es", "ly", "s", "ением", "ении", "ению",
            "ения", "ение", "ами", "ями", "ыми", "ими", "ого", "его", "ому",
            "ему", "ых", "их", "ая", "ое", "ие", "ые", "ую", "юю", "ов",
            "ев", "ей", "ой", "ый", "ий", "ем", "ом", "ам", "ям", "ах",
            "ях", "ать", "ять", "ить", "еть", "уть", "ыть", "а", "я", "о",
            "е", "у", "ю", "ы", "и", "ь",
        ]
        return raw.sorted { $0.count > $1.count }
    }()

    private static let stopWords: Set<String> = [
        "и", "в", "во", "на", "с", "со", "для", "по", "о", "об", "от", "до",
        "из", "к", "ко", "у", "же", "ли", "бы", "не", "ни", "но", "или", "а",
        "я", "мы", "вы", "он", "она", "они", "это", "этот", "эта", "как",
        "что", "чтобы", "мне", "меня", "мой", "моя", "мое", "мои", "нам",
        "нас", "наш", "надо", "нужно", "хочу", "хотел", "можешь", "можно",
        "сделай", "пожалуйста", "дай", "подскажи", "помоги", "please", "the",
        "a", "an", "to", "for", "of", "and", "or", "with", "can", "could",
        "you", "my", "me", "i", "we", "how", "what", "this", "that", "is",
        "are", "it", "in", "on", "do", "make", "help", "give", "some",
        "about", "from",
    ]
}
