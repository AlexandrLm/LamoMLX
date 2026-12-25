import Foundation
import os

/// One vector space. Vectors of different spaces are never compared.
nonisolated struct EmbeddingSpace: Hashable, Sendable {
    nonisolated enum Provider: String, Sendable {
        case gemma
        case naturalLanguage
    }

    let provider: Provider
    let modelID: String
    let dimension: Int
    let recipe: Int
}

/// Chooses the best embedding model that is available right now: Gemma when
/// downloaded and the device has room, otherwise the system NaturalLanguage
/// model for the text's script, otherwise none (full-text search only).
actor NotebookEmbedder {
    static let shared = NotebookEmbedder()

    /// MRL dimension for stored vectors: 512 of 768 loses almost nothing on
    /// MTEB and saves a third of the memory and the dot products.
    static let gemmaDimension = 512

    /// Follows the build on the device: after another one is downloaded the
    /// sources are indexed again.
    static var gemmaSpace: EmbeddingSpace {
        EmbeddingSpace(
            provider: .gemma, modelID: TextEmbeddingModel.repositoryID,
            dimension: gemmaDimension, recipe: TextEmbeddingRecipe.version)
    }

    /// False only in the eval, to measure the system embeddings.
    private let usesGemma: Bool

    init(usesGemma: Bool = true) {
        self.usesGemma = usesGemma
    }

    /// Gemma failed to load in this process (memory); do not retry on every
    /// batch.
    private var gemmaUnavailable = false

    var isGemmaDownloaded: Bool { TextEmbeddingService.isDownloaded() }

    /// The space new documents are indexed in.
    func preferredSpace(sampleText: String) async -> EmbeddingSpace? {
        if await gemmaReady() { return Self.gemmaSpace }
        return naturalLanguageSpace(for: sampleText)
    }

    func naturalLanguageSpace(for text: String) -> EmbeddingSpace? {
        guard let model = NaturalLanguageEmbedder.model(forText: text) else { return nil }
        return EmbeddingSpace(
            provider: .naturalLanguage, modelID: model.id, dimension: model.dimension,
            recipe: NaturalLanguageEmbedder.spaceVersion)
    }

    /// Loads Gemma if it is downloaded. Returns false when it is missing or
    /// does not fit; callers fall back without failing.
    func gemmaReady() async -> Bool {
        guard usesGemma, !gemmaUnavailable, TextEmbeddingService.isDownloaded() else { return false }
        do {
            try await TextEmbeddingService.shared.loadIfNeeded()
            return true
        } catch {
            if case RetrievalError.insufficientMemory = error {
                // Memory can free up later (model unloaded); allow a retry.
                return false
            }
            // The app went to the background; the model itself is fine.
            if error is GPUWorkInterrupted || error is CancellationError { return false }
            AppLog.notebook.error("Text encoder did not load: \(error, privacy: .public)")
            gemmaUnavailable = true
            return false
        }
    }

    func resetAvailability() {
        gemmaUnavailable = false
    }

    /// Passage vectors. `titles` are heading paths for EmbeddingGemma's
    /// `title:` field; the NaturalLanguage model gets title and text joined.
    func embedDocuments(
        _ texts: [String], titles: [String], in space: EmbeddingSpace
    ) async throws -> [[Float]?] {
        switch space.provider {
        case .gemma:
            let inputs = zip(texts, titles).map { text, title in
                TextEmbeddingRecipe.input(for: text, kind: .titledDocument(title))
            }
            let vectors = try await TextEmbeddingService.shared.embed(
                inputs: inputs, dimension: space.dimension)
            return vectors.map { Optional($0) }
        case .naturalLanguage:
            let joined = zip(texts, titles).map { text, title in
                title.isEmpty ? text : title + "\n" + text
            }
            let results = await NaturalLanguageEmbedder.shared.embed(joined)
            return results.map { result in
                guard let result, result.model.id == space.modelID else { return nil }
                return result.vector
            }
        }
    }

    func embedQuery(_ text: String, in space: EmbeddingSpace) async throws -> [Float]? {
        switch space.provider {
        case .gemma:
            // Vectors of another build may still be stored for the source.
            guard space.modelID == TextEmbeddingModel.repositoryID, await gemmaReady() else {
                return nil
            }
            return try await TextEmbeddingService.shared.embed(
                [text], as: .question, dimension: space.dimension
            ).first
        case .naturalLanguage:
            guard let result = await NaturalLanguageEmbedder.shared.embed([text]).first,
                let result, result.model.id == space.modelID
            else { return nil }
            return result.vector
        }
    }

    /// Sentence vectors for citation checks, in the Gemma space only: the
    /// NaturalLanguage model is too coarse to separate close sentences.
    func embedForVerification(_ texts: [String]) async -> [[Float]]? {
        guard TextEmbeddingService.isDownloaded(),
            await TextEmbeddingService.shared.isLoaded
        else { return nil }
        return try? await TextEmbeddingService.shared.embed(
            texts, as: .document, dimension: Self.gemmaDimension)
    }

    func unload() async {
        await TextEmbeddingService.shared.unload()
        await NaturalLanguageEmbedder.shared.unload()
    }
}
