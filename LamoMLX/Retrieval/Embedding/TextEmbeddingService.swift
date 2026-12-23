import Foundation
import HuggingFace
import MLX
import MLXEmbedders
import MLXLMCommon

#if os(iOS)
    import os
#endif

/// Owns the EmbeddingGemma text encoder. Loading is explicit and lazy;
/// retrieval never downloads weights behind the user's back.
actor TextEmbeddingService {
    /// One shared container, loaded lazily, so no two callers ever load the
    /// same weights twice.
    static let shared = TextEmbeddingService()

    private var container: EmbedderModelContainer?
    private var loadTask: Task<Void, Error>?
    private var isUnloading = false
    private var activeEmbeds = 0
    private var unloadWaiters: [CheckedContinuation<Void, Never>] = []

    static func isDownloaded(modelID: String = TextEmbeddingModel.repositoryID) -> Bool {
        TextEmbeddingModel.isDownloaded(modelID: modelID)
    }

    static func cachedDirectory(
        modelID: String = TextEmbeddingModel.repositoryID
    ) -> URL? {
        TextEmbeddingModel.cachedDirectory(modelID: modelID)
    }

    /// Downloads the text snapshot only. The UI calls this from the model card,
    /// so a 320 MB transfer never starts as a side effect of a chat message.
    func download(
        modelID: String = TextEmbeddingModel.repositoryID,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> URL {
        _ = try await HubDownloader().download(
            id: modelID,
            revision: modelID == TextEmbeddingModel.repositoryID
                ? TextEmbeddingModel.revision : nil,
            matching: TextEmbeddingModel.downloadPatterns,
            useLatest: false,
            progressHandler: { update in
                progress(min(max(update.fractionCompleted, 0), 1))
            })
        guard let directory = TextEmbeddingModel.cachedDirectory(modelID: modelID) else {
            throw RetrievalError.modelNotDownloaded
        }
        return directory
    }

    /// Loads the already-downloaded text component. Audio and vision weights
    /// are not downloaded at all; excluding the media components keeps the
    /// loader from expecting their tensors.
    func loadIfNeeded(modelID: String = TextEmbeddingModel.repositoryID) async throws {
        guard !isUnloading else { throw RetrievalError.modelUnavailable }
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

    var isLoaded: Bool { container != nil }

    private func performLoad(modelID: String) async throws {
        guard container == nil else { return }
        MLXMemoryPolicy.apply()
        #if os(iOS)
            // The text encoder peaks around 700 MB. Refuse to load it when the
            // app's remaining budget is too small; FTS still works.
            let available = os_proc_available_memory()
            if available > 0, available < 1_100_000_000 {
                throw RetrievalError.insufficientMemory
            }
        #endif
        guard let directory = TextEmbeddingModel.cachedDirectory(modelID: modelID) else {
            throw RetrievalError.modelNotDownloaded
        }
        var configuration = ModelConfiguration(directory: directory)
        configuration.excludedComponents = [.vision, .audio]
        let loaded = try await GPUWorkGate.shared.perform { [configuration] _ in
            try await EmbedderModelFactory.shared.loadContainer(
                from: HubDownloader(),
                using: HuggingFaceTokenizerLoader(),
                configuration: configuration)
        }
        try Task.checkCancellation()
        container = loaded
    }

    /// Embeds a batch with the query or document prefix, then applies the
    /// requested Matryoshka dimension and normalizes again.
    func embed(
        _ texts: [String],
        as kind: TextEmbeddingKind,
        dimension: Int = TextEmbeddingModel.fullDimension
    ) async throws -> [[Float]] {
        try await embed(
            inputs: texts.map { TextEmbeddingRecipe.input(for: $0, kind: kind) },
            dimension: dimension)
    }

    /// Embeds inputs that already carry their recipe prefix, so one batch can
    /// mix passages with different titles.
    func embed(
        inputs texts: [String],
        dimension: Int = TextEmbeddingModel.fullDimension
    ) async throws -> [[Float]] {
        guard !texts.isEmpty else { return [] }
        guard let container else { throw RetrievalError.modelUnavailable }
        activeEmbeds += 1
        defer { finishEmbed() }
        let cappedDimension = min(max(dimension, 1), TextEmbeddingModel.fullDimension)
        var results: [[Float]] = []
        results.reserveCapacity(texts.count)

        for start in stride(from: 0, to: texts.count, by: TextEmbeddingRecipe.maxBatchSize) {
            let end = min(start + TextEmbeddingRecipe.maxBatchSize, texts.count)
            let batch = Array(texts[start..<end])
            let vectors = try await Self.vectors(for: batch, in: container)
            for vector in vectors {
                let trimmed =
                    vector.count > cappedDimension
                    ? Array(vector.prefix(cappedDimension)) : vector
                guard let normalized = VectorCodec.normalized(trimmed) else {
                    throw RetrievalError.invalidEmbedding(
                        String(localized: "нечисловое значение"))
                }
                results.append(normalized)
            }
        }
        return results
    }

    /// One padded batch through the encoder.
    private static func vectors(
        for batch: [String], in container: EmbedderModelContainer
    ) async throws -> [[Float]] {
        try await GPUWorkGate.shared.perform { _ in
            await container.perform { context -> [[Float]] in
                // Passages are ~400 tokens; 1K keeps a stray huge input from
                // allocating a quadratic attention matrix.
                let encodings = batch.map { text in
                    Array(
                        context.tokenizer.encode(text: text, addSpecialTokens: true).prefix(
                            1_024))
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
                let vectors = pooled.map { $0.asArray(Float.self) }
                // Every batch has its own padded shape, so its buffers are
                // rarely reused by the next one; return them instead.
                Memory.clearCache()
                return vectors
            }
        }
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
