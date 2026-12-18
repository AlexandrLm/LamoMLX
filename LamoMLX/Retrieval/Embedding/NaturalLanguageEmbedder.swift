import Foundation
import NaturalLanguage

/// Identity of one system contextual-embedding model. Apple ships separate
/// models per script family, so the space is keyed by model identifier and
/// revision rather than by language.
nonisolated struct NaturalLanguageEmbeddingModel: Equatable, Sendable {
    let id: String
    let dimension: Int
    let maximumSequenceLength: Int
}

nonisolated struct NaturalLanguageEmbedding: Sendable {
    let model: NaturalLanguageEmbeddingModel
    let language: String
    let vector: [Float]
}

/// Cheap semantic fallback built on `NLContextualEmbedding`. Unlike the MLX
/// checkpoint it needs no download managed by the app and no 700 MB encoder,
/// but it returns one vector per token, so callers get mean-pooled vectors.
/// Assets are never requested implicitly: when the OS has not installed them,
/// the caller keeps using FTS5.
actor NaturalLanguageEmbedder {
    static let shared = NaturalLanguageEmbedder()

    /// Bumped when language routing or pooling changes; stored with every
    /// vector so old spaces are never mixed with new ones.
    static let spaceVersion = 1

    private static let maximumLoadedModels = 2
    private static let candidateLanguages: [NLLanguage] = [
        .english, .russian, .simplifiedChinese, .hindi, .thai,
    ]

    private struct LoadedModel {
        let embedding: NLContextualEmbedding
        var lastUsed: UInt64
    }

    private var loaded: [String: LoadedModel] = [:]
    private var clock: UInt64 = 0

    // MARK: - Discovery

    static func modelID(_ embedding: NLContextualEmbedding) -> String {
        "\(embedding.modelIdentifier)@\(embedding.revision)"
    }

    /// Returns metadata only when the assets are already on device. The model
    /// object itself is not loaded here.
    static func model(for language: NLLanguage) -> NaturalLanguageEmbeddingModel? {
        guard let embedding = NLContextualEmbedding(language: language),
            embedding.hasAvailableAssets
        else { return nil }
        return NaturalLanguageEmbeddingModel(
            id: modelID(embedding),
            dimension: embedding.dimension,
            maximumSequenceLength: embedding.maximumSequenceLength)
    }

    /// All installed script models, deduplicated: English and German, for
    /// example, share the same Latin model.
    static func availableModels() -> [NaturalLanguageEmbeddingModel] {
        var seen = Set<String>()
        var models: [NaturalLanguageEmbeddingModel] = []
        for language in candidateLanguages {
            guard let model = model(for: language),
                seen.insert(model.id).inserted
            else { continue }
            models.append(model)
        }
        return models
    }

    /// Picks a script model for a memory or query. Cyrillic is chosen whenever
    /// it is at least as common as Latin, because mixed Russian/English text
    /// otherwise gets routed to the Latin model by the language recognizer.
    static func language(for text: String) -> NLLanguage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var cyrillic = 0
        var latin = 0
        var cjk = 0
        for scalar in trimmed.unicodeScalars {
            switch scalar.value {
            case 0x0400...0x04FF:
                cyrillic += 1
            case 0x0041...0x005A, 0x0061...0x007A:
                latin += 1
            case 0x3040...0x30FF, 0x4E00...0x9FFF, 0xAC00...0xD7AF:
                cjk += 1
            default:
                break
            }
        }

        if cyrillic > 0, cyrillic >= latin {
            return .russian
        }
        if cjk > 0 {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(trimmed)
            if let language = recognizer.dominantLanguage,
                NLContextualEmbedding(language: language) != nil
            {
                return language
            }
            return .simplifiedChinese
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        if let language = recognizer.dominantLanguage, model(for: language) != nil {
            return language
        }
        return latin > 0 ? .english : nil
    }

    static func model(forText text: String) -> NaturalLanguageEmbeddingModel? {
        guard let language = language(for: text) else { return nil }
        return model(for: language)
    }

    // MARK: - Embedding

    /// One optional vector per input. Unsupported languages, missing assets and
    /// per-text failures return nil instead of failing a whole indexing batch.
    func embed(_ texts: [String]) -> [NaturalLanguageEmbedding?] {
        texts.map { text in
            guard let language = Self.language(for: text),
                let model = Self.model(for: language),
                let embedding = loadModel(
                    for: language, modelID: model.id),
                let vector = pooledVector(
                    text, language: language, embedding: embedding)
            else { return nil }
            return NaturalLanguageEmbedding(
                model: model, language: language.rawValue, vector: vector)
        }
    }

    func unload() {
        for entry in loaded.values {
            entry.embedding.unload()
        }
        loaded.removeAll()
    }

    // MARK: - Private

    private func loadModel(
        for language: NLLanguage, modelID: String
    ) -> NLContextualEmbedding? {
        clock &+= 1
        if var entry = loaded[modelID] {
            entry.lastUsed = clock
            loaded[modelID] = entry
            return entry.embedding
        }
        guard let embedding = NLContextualEmbedding(language: language),
            Self.modelID(embedding) == modelID,
            embedding.hasAvailableAssets
        else { return nil }
        do {
            try embedding.load()
        } catch {
            return nil
        }
        loaded[modelID] = LoadedModel(embedding: embedding, lastUsed: clock)
        evictIfNeeded()
        return embedding
    }

    private func evictIfNeeded() {
        while loaded.count > Self.maximumLoadedModels {
            guard let oldest = loaded.min(by: { $0.value.lastUsed < $1.value.lastUsed })
            else { return }
            loaded.removeValue(forKey: oldest.key)
            oldest.value.embedding.unload()
        }
    }

    /// `NLContextualEmbedding` has a ~256-token limit. Long chunks are split
    /// into character windows and all token vectors are averaged together, so
    /// the tail of a chunk still contributes to its representation.
    private func pooledVector(
        _ text: String,
        language: NLLanguage,
        embedding: NLContextualEmbedding
    ) -> [Float]? {
        let dimension = embedding.dimension
        guard dimension > 0 else { return nil }
        let windowLength = max(embedding.maximumSequenceLength, 32) * 2

        var sum = [Double](repeating: 0, count: dimension)
        var tokenCount = 0
        var start = text.startIndex
        while start < text.endIndex {
            let end =
                text.index(start, offsetBy: windowLength, limitedBy: text.endIndex)
                ?? text.endIndex
            let window = String(text[start..<end])
            start = end
            guard !window.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }
            guard let result = try? embedding.embeddingResult(
                for: window, language: language)
            else { continue }
            result.enumerateTokenVectors(
                in: result.string.startIndex..<result.string.endIndex
            ) { vector, _ in
                let limit = min(vector.count, dimension)
                for index in 0..<limit {
                    sum[index] += vector[index]
                }
                tokenCount += 1
                return true
            }
        }

        guard tokenCount > 0 else { return nil }
        let mean = sum.map { Float($0 / Double(tokenCount)) }
        return MemoryVectorCodec.normalized(mean)
    }
}
