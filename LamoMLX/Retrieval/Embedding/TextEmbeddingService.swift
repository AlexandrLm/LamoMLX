import Foundation
import HuggingFace
import MLX
import MLXEmbedders
import MLXLMCommon

#if os(iOS)
    import os
#endif

/// Owns the EmbeddingGemma container. Loading is explicit and lazy; retrieval
/// never downloads weights behind the user's back.
actor MemoryEmbeddingService {
    /// One container is shared by memory retrieval and skill discovery. It is
    /// still loaded lazily; sharing only avoids loading the same weights twice.
    static let shared = MemoryEmbeddingService()

    private var container: EmbedderModelContainer?
    private var loadTask: Task<Void, Error>?
    private var isUnloading = false
    private var activeEmbeds = 0
    private var unloadWaiters: [CheckedContinuation<Void, Never>] = []

    static func isDownloaded(modelID: String = MemoryEmbeddingModel.repositoryID) -> Bool {
        MemoryEmbeddingModel.isDownloaded(modelID: modelID)
    }

    static func cachedDirectory(
        modelID: String = MemoryEmbeddingModel.repositoryID
    ) -> URL? {
        MemoryEmbeddingModel.cachedDirectory(modelID: modelID)
    }

    /// Downloads the snapshot only. The UI calls this from the model card, so a
    /// 1.2 GB transfer never starts as a side effect of a chat message.
    func download(
        modelID: String = MemoryEmbeddingModel.repositoryID,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> URL {
        _ = try await HubDownloader().download(
            id: modelID,
            revision: nil,
            matching: MemoryEmbeddingModel.downloadPatterns,
            useLatest: false,
            progressHandler: { update in
                progress(min(max(update.fractionCompleted, 0), 1))
            })
        guard let directory = MemoryEmbeddingModel.cachedDirectory(modelID: modelID) else {
            throw MemoryError.modelNotDownloaded
        }
        return directory
    }

    /// Loads the already-downloaded text component. Media components are
    /// excluded explicitly, matching the plan's RAM policy.
    func loadIfNeeded(modelID: String = MemoryEmbeddingModel.repositoryID) async throws {
        guard !isUnloading else { throw MemoryError.modelUnavailable }
        guard container == nil else { return }
        if let loadTask {
            try await loadTask.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            try await self.performLoad(modelID: modelID)
        }
        loadTask = task
        do {
            try await task.value
            loadTask = nil
        } catch {
            loadTask = nil
            throw error
        }
    }

    private func performLoad(modelID: String) async throws {
        guard container == nil else { return }
        #if os(iOS)
            // The text encoder peaks around 700 MB. Refuse to load it when the
            // app's remaining budget is too small; FTS still works.
            let available = os_proc_available_memory()
            if available > 0, available < 1_100_000_000 {
                throw MemoryError.unavailable(
                    String(localized: "Недостаточно свободной памяти для модели эмбеддингов."))
            }
        #endif
        guard let directory = MemoryEmbeddingModel.cachedDirectory(modelID: modelID) else {
            throw MemoryError.modelNotDownloaded
        }
        var configuration = ModelConfiguration(directory: directory)
        configuration.excludedComponents = [.vision, .audio]
        let loaded = try await EmbedderModelFactory.shared.loadContainer(
            from: HubDownloader(),
            using: HuggingFaceTokenizerLoader(),
            configuration: configuration)
        try Task.checkCancellation()
        container = loaded
    }

    /// Embeds a batch with the query or document prefix, then applies the
    /// requested Matryoshka dimension and normalizes again.
    func embed(
        _ texts: [String],
        as kind: MemoryEmbeddingKind,
        dimension: Int = MemoryEmbeddingModel.fullDimension
    ) async throws -> [[Float]] {
        guard !texts.isEmpty else { return [] }
        guard let container else { throw MemoryError.modelUnavailable }
        activeEmbeds += 1
        defer { finishEmbed() }
        let cappedDimension = min(max(dimension, 1), MemoryEmbeddingModel.fullDimension)
        var results: [[Float]] = []
        results.reserveCapacity(texts.count)

        for start in stride(from: 0, to: texts.count, by: MemoryEmbeddingRecipe.maxBatchSize) {
            let end = min(start + MemoryEmbeddingRecipe.maxBatchSize, texts.count)
            let batch = texts[start..<end].map {
                MemoryEmbeddingRecipe.input(for: $0, kind: kind)
            }
            let vectors = await container.perform { context -> [[Float]] in
                let encodings = batch.map { text in
                    Array(
                        context.tokenizer.encode(text: text, addSpecialTokens: true).prefix(
                            8_192))
                }
                let maxLength = max(encodings.map(\.count).max() ?? 1, 1)
                let padID = context.tokenizer.convertTokenToId("<pad>") ?? 0
                let padded = stacked(
                    encodings.map { ids in
                        MLXArray(
                            ids
                                + Array(
                                    repeating: padID,
                                    count: maxLength - ids.count))
                    })
                let mask = stacked(
                    encodings.map { ids in
                        MLXArray(
                            Array(repeating: true, count: ids.count)
                                + Array(repeating: false, count: maxLength - ids.count))
                    })
                let tokenTypes = MLXArray.zeros(like: padded)
                let pooled = context.pooling(
                    context.model(
                        padded, positionIds: nil, tokenTypeIds: tokenTypes,
                        attentionMask: mask),
                    normalize: true, applyLayerNorm: false)
                pooled.eval()
                return pooled.map { $0.asArray(Float.self) }
            }
            for vector in vectors {
                let trimmed =
                    vector.count > cappedDimension
                    ? Array(vector.prefix(cappedDimension)) : vector
                guard let normalized = MemoryVectorCodec.normalized(trimmed) else {
                    throw MemoryError.invalidEmbedding("non-finite embedding")
                }
                results.append(normalized)
            }
        }
        return results
    }

    func unload() async {
        isUnloading = true
        defer { isUnloading = false }
        let pendingLoad = loadTask
        pendingLoad?.cancel()
        loadTask = nil
        if let pendingLoad {
            _ = try? await pendingLoad.value
        }
        while activeEmbeds > 0 {
            await withCheckedContinuation { continuation in
                unloadWaiters.append(continuation)
            }
        }
        guard container != nil else { return }
        container = nil
        Memory.clearCache()
    }

    func handleMemoryPressure() async {
        await unload()
    }

    private func finishEmbed() {
        activeEmbeds = max(0, activeEmbeds - 1)
        guard activeEmbeds == 0 else { return }
        let waiters = unloadWaiters
        unloadWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }
}
