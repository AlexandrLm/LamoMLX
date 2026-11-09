import Foundation

/// Owns all vector-building passes over the passive archive. The controller
/// supplies the current model ID and UI-state callbacks; this type does not
/// touch SwiftUI or the transcript.
@MainActor
final class MemoryIndexer {
    private let store: MemoryStore
    private let embedding: MemoryEmbeddingService
    private let naturalLanguage: NaturalLanguageEmbedder
    private let modelID: () -> String
    private let isPrimaryReady: () -> Bool
    private let onPrimaryReady: () -> Void
    private let onError: (Error) -> Void

    init(
        store: MemoryStore,
        embedding: MemoryEmbeddingService,
        naturalLanguage: NaturalLanguageEmbedder,
        modelID: @escaping () -> String,
        isPrimaryReady: @escaping () -> Bool,
        onPrimaryReady: @escaping () -> Void,
        onError: @escaping (Error) -> Void
    ) {
        self.store = store
        self.embedding = embedding
        self.naturalLanguage = naturalLanguage
        self.modelID = modelID
        self.isPrimaryReady = isPrimaryReady
        self.onPrimaryReady = onPrimaryReady
        self.onError = onError
    }

    // MARK: - Primary index

    func indexMemories(allowLoad: Bool = false) async {
        guard !Task.isCancelled else { return }
        guard MemoryEmbeddingService.isDownloaded(modelID: modelID()) else { return }
        if !isPrimaryReady() {
            guard allowLoad else { return }
            do {
                try await embedding.loadIfNeeded(modelID: modelID())
                onPrimaryReady()
            } catch {
                onError(error)
                return
            }
        }
        guard isPrimaryReady() else { return }

        do {
            if let active = try await store.activeSpace(
                for: .embeddingGemma,
                modelID: modelID(),
                dim: MemorySettings.embeddingDimension)
            {
                let missing = try await store.missingActiveMemoryIDs(space: active)
                guard !missing.isEmpty else { return }
                try await embed(memoryIDs: missing, into: active)
            } else {
                let space = try await store.beginSpace(
                    provider: .embeddingGemma,
                    modelID: modelID(),
                    dim: MemorySettings.embeddingDimension)
                let memories = try await store.activeMemories(limit: 5_000)
                try await embed(memoryIDs: memories.map(\.id), into: space)
                try await store.activateSpace(space)
            }
        } catch {
            onError(error)
        }
    }

    func indexChunks(allowLoad: Bool = false, ids: [UUID]? = nil) async {
        guard !Task.isCancelled else { return }
        guard MemoryEmbeddingService.isDownloaded(modelID: modelID()) else { return }
        if !isPrimaryReady() {
            guard allowLoad else { return }
            do {
                try await embedding.loadIfNeeded(modelID: modelID())
                onPrimaryReady()
            } catch {
                onError(error)
                return
            }
        }
        guard isPrimaryReady() else { return }

        do {
            var space = try await store.activeSpace(
                for: .embeddingGemma,
                modelID: modelID(),
                dim: MemorySettings.embeddingDimension)
            if space == nil {
                await indexMemories(allowLoad: allowLoad)
                space = try await store.activeSpace(
                    for: .embeddingGemma,
                    modelID: modelID(),
                    dim: MemorySettings.embeddingDimension)
            }
            guard let space else { return }
            let missing: [UUID]
            if let ids {
                missing = ids
            } else {
                missing = try await store.missingChunkIDs(space: space)
            }
            guard !missing.isEmpty else { return }
            try await embedChunks(ids: missing, into: space)
        } catch {
            onError(error)
        }
    }

    private func embed(
        memoryIDs: [UUID], into space: MemoryEmbeddingSpace
    ) async throws {
        guard !memoryIDs.isEmpty else { return }
        var byID: [UUID: MemoryItem] = [:]
        for id in memoryIDs {
            if let item = try await store.memory(id: id) { byID[id] = item }
        }
        let ordered = memoryIDs.compactMap { byID[$0] }
        for start in stride(
            from: 0, to: ordered.count, by: MemoryEmbeddingRecipe.maxBatchSize)
        {
            try Task.checkCancellation()
            let end = min(start + MemoryEmbeddingRecipe.maxBatchSize, ordered.count)
            let batch = Array(ordered[start..<end])
            let vectors = try await embedding.embed(
                batch.map(\.text), as: .document, dimension: space.dim)
            for (item, vector) in zip(batch, vectors) {
                try await store.storeEmbedding(
                    memoryID: item.id, space: space, vector: vector)
            }
        }
        try await store.refreshSpaceCounts()
    }

    private func embedChunks(
        ids: [UUID], into space: MemoryEmbeddingSpace
    ) async throws {
        let chunks = try await store.chunks(ids: ids)
        guard !chunks.isEmpty else { return }
        for start in stride(
            from: 0, to: chunks.count, by: MemoryEmbeddingRecipe.maxBatchSize)
        {
            try Task.checkCancellation()
            let end = min(start + MemoryEmbeddingRecipe.maxBatchSize, chunks.count)
            let batch = Array(chunks[start..<end])
            let vectors = try await embedding.embed(
                batch.map(\.text), as: .document, dimension: space.dim)
            for (chunk, vector) in zip(batch, vectors) {
                try await store.storeChunkEmbedding(
                    chunkID: chunk.id, space: space, vector: vector)
            }
        }
    }

    // MARK: - NaturalLanguage fallback

    /// Keeps the system-model index current. It runs only while the Gemma
    /// checkpoint is absent; with Gemma installed the NL index is neither
    /// built nor read.
    func indexNaturalLanguage(
        memoryIDs: [UUID]? = nil,
        chunkIDs: [UUID]? = nil
    ) async {
        await indexNaturalLanguageMemories(ids: memoryIDs)
        await indexNaturalLanguageChunks(ids: chunkIDs)
    }

    private func indexNaturalLanguageMemories(ids: [UUID]? = nil) async {
        guard !Task.isCancelled,
            !MemoryEmbeddingService.isDownloaded(modelID: modelID())
        else { return }
        let models = NaturalLanguageEmbedder.availableModels()
        guard !models.isEmpty else { return }

        let items: [MemoryItem]
        if let ids {
            var fetched: [MemoryItem] = []
            for id in ids {
                if let item = try? await store.memory(id: id) { fetched.append(item) }
            }
            items = fetched.filter { $0.status == .active }
        } else {
            items = (try? await store.activeMemories(limit: 5_000)) ?? []
        }
        guard !items.isEmpty else { return }
        let grouped = Dictionary(grouping: items) {
            NaturalLanguageEmbedder.model(forText: $0.text)?.id
        }

        for model in models {
            guard !Task.isCancelled else { return }
            guard let candidates = grouped[model.id], !candidates.isEmpty else { continue }
            do {
                let space = try await store.beginSpace(
                    provider: .naturalLanguage,
                    modelID: model.id,
                    dim: model.dimension,
                    version: NaturalLanguageEmbedder.spaceVersion)
                let pending: [MemoryItem]
                if ids == nil {
                    let missing = Set(
                        try await store.missingActiveMemoryIDs(space: space))
                    pending = candidates.filter { missing.contains($0.id) }
                } else {
                    pending = candidates
                }
                guard !pending.isEmpty else {
                    try await store.activateSpace(space, requireComplete: false)
                    continue
                }
                for start in stride(
                    from: 0, to: pending.count,
                    by: MemoryEmbeddingRecipe.maxBatchSize)
                {
                    try Task.checkCancellation()
                    let end = min(
                        start + MemoryEmbeddingRecipe.maxBatchSize, pending.count)
                    let batch = Array(pending[start..<end])
                    let vectors = await naturalLanguage.embed(batch.map(\.text))
                    for (item, result) in zip(batch, vectors) {
                        guard let result, result.model.id == model.id else { continue }
                        try await store.storeEmbedding(
                            memoryID: item.id, space: space, vector: result.vector)
                    }
                }
                try await store.refreshSpaceCounts()
                try await store.activateSpace(space, requireComplete: false)
            } catch is CancellationError {
                return
            } catch {
                onError(error)
            }
        }
    }

    private func indexNaturalLanguageChunks(ids: [UUID]? = nil) async {
        guard !Task.isCancelled,
            !MemoryEmbeddingService.isDownloaded(modelID: modelID())
        else { return }
        let models = NaturalLanguageEmbedder.availableModels()
        guard !models.isEmpty else { return }

        let chunks: [ConversationChunk]
        if let ids {
            chunks = (try? await store.chunks(ids: ids)) ?? []
        } else {
            chunks = (try? await store.chunks(limit: 5_000)) ?? []
        }
        guard !chunks.isEmpty else { return }
        let grouped = Dictionary(grouping: chunks) {
            NaturalLanguageEmbedder.model(forText: $0.text)?.id
        }

        for model in models {
            guard !Task.isCancelled else { return }
            guard let candidates = grouped[model.id], !candidates.isEmpty else { continue }
            do {
                let space = try await store.beginSpace(
                    provider: .naturalLanguage,
                    modelID: model.id,
                    dim: model.dimension,
                    version: NaturalLanguageEmbedder.spaceVersion)
                let pending: [ConversationChunk]
                if ids == nil {
                    let missing = Set(try await store.missingChunkIDs(space: space))
                    pending = candidates.filter { missing.contains($0.id) }
                } else {
                    pending = candidates
                }
                guard !pending.isEmpty else {
                    try await store.activateSpace(space, requireComplete: false)
                    continue
                }
                for start in stride(
                    from: 0, to: pending.count,
                    by: MemoryEmbeddingRecipe.maxBatchSize)
                {
                    try Task.checkCancellation()
                    let end = min(
                        start + MemoryEmbeddingRecipe.maxBatchSize, pending.count)
                    let batch = Array(pending[start..<end])
                    let vectors = await naturalLanguage.embed(batch.map(\.text))
                    for (chunk, result) in zip(batch, vectors) {
                        guard let result, result.model.id == model.id else { continue }
                        try await store.storeChunkEmbedding(
                            chunkID: chunk.id, space: space, vector: result.vector)
                    }
                }
                try await store.refreshSpaceCounts()
                try await store.activateSpace(space, requireComplete: false)
            } catch is CancellationError {
                return
            } catch {
                onError(error)
            }
        }
    }
}
