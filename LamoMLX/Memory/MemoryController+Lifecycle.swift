import Foundation
import HuggingFace

#if os(iOS)
    import os
#endif

extension MemoryController {
    // MARK: - Lifecycle

    /// Called after the chat model becomes ready. Text indexing is cheap and
    /// starts immediately; embedding weights load lazily because they can add
    /// ~600–700 MB beside LFM3.
    func handleEngineReady() {
        resumePendingJobs()
        scheduleNaturalLanguageBackfill()
        Task { [weak self] in
            await self?.backfillHistory()
            await self?.consolidateIfNeeded()
        }
    }

    /// One full pass per launch is only needed while the Gemma checkpoint is
    /// absent. Later turns embed their own facts and chunks.
    private func scheduleNaturalLanguageBackfill() {
        guard !naturalLanguageBackfillStarted, !isPrimaryEmbeddingAvailable,
            store != nil, !NaturalLanguageEmbedder.availableModels().isEmpty
        else { return }
        naturalLanguageBackfillStarted = true
        runBackground { [weak self] in
            guard let self else { return }
            await self.indexer?.indexNaturalLanguage()
        }
    }

    func handleSceneActive() {
        recoverFromLowMemoryIfPossible()
        resumePendingJobs()
    }

    /// Clears a transient `.lowMemory` marker once memory headroom returns so
    /// diagnostics reflect `.notLoaded` instead of sticking on low memory.
    func recoverFromLowMemoryIfPossible() {
        guard embeddingState == .lowMemory else { return }
        #if os(iOS)
            let available = os_proc_available_memory()
            if available > 0, available < 1_100_000_000 {
                return
            }
        #endif
        embeddingState =
            MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
            ? .downloaded : .notDownloaded
    }

    /// Embedding weights are auxiliary: release them when the app leaves the
    /// foreground, but keep the chat model and its KV cache intact.
    func handleAppBackground() {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        Task { await embedding.unload() }
        Task { await naturalLanguage.unload() }
        cache.removeAll()
        embeddingState =
            MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
            ? .downloaded : .notDownloaded
    }

    func handleMemoryPressure() {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        Task { await embedding.handleMemoryPressure() }
        Task { await naturalLanguage.unload() }
        cache.removeAll()
        embeddingState =
            MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
            ? .lowMemory : .notDownloaded
    }

    private func loadEmbedderIfPossible() async {
        guard MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID) else {
            embeddingState = .notDownloaded
            return
        }
        embeddingState = .loading
        do {
            try await embedding.loadIfNeeded(modelID: settings.embeddingModelID)
            embeddingState = .ready
            scheduleIdleUnload()
        } catch {
            embeddingState = .failed(error.localizedDescription)
        }
    }

    func scheduleIdleUnload() {
        idleUnloadTask?.cancel()
        // Capture the delay up front so the pending task does not keep the
        // controller alive through the whole idle window.
        idleUnloadTask = Task { [weak self, delay = idleUnloadDelay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            await self.embedding.unload()
            self.embeddingState =
                MemoryEmbeddingService.isDownloaded(modelID: self.settings.embeddingModelID)
                ? .downloaded : .notDownloaded
        }
    }

    func downloadEmbeddingModel() async {
        guard !MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID) else {
            await naturalLanguage.unload()
            await loadEmbedderIfPossible()
            return
        }
        isWorking = true
        embeddingDownloadProgress = 0
        defer {
            isWorking = false
            embeddingDownloadProgress = nil
        }
        do {
            _ = try await embedding.download(modelID: settings.embeddingModelID) { [weak self] value in
                Task { @MainActor [weak self] in
                    self?.embeddingDownloadProgress = value
                }
            }
            // Gemma is present now; NL must not stay loaded or be used.
            await naturalLanguage.unload()
            embeddingState = .loading
            await loadEmbedderIfPossible()
            if embeddingState == .ready {
                await rebuildEmbeddingIndex()
            }
        } catch {
            embeddingState = .failed(error.localizedDescription)
            lastError = error.localizedDescription
        }
    }

    /// Removes the downloaded checkpoint and its vectors. Facts and chunks
    /// themselves survive and stay searchable through FTS5; without the
    /// checkpoint the NaturalLanguage index is rebuilt from scratch.
    func deleteEmbeddingModel() async {
        await embedding.unload()
        cache.removeAll()
        if let repo = Repo.ID(rawValue: settings.embeddingModelID) {
            let cache = HubCache.default
            let manager = FileManager.default
            try? manager.removeItem(
                at: cache.repoDirectory(repo: repo, kind: .model))
            try? manager.removeItem(
                at: cache.metadataDirectory(repo: repo, kind: .model))
        }
        if let store {
            _ = try? await store.deleteEmbeddings(provider: .embeddingGemma)
            // Vectors accumulated while Gemma was absent are no longer
            // trustworthy after edits made with Gemma; rebuild them.
            _ = try? await store.deleteEmbeddings(provider: .naturalLanguage)
        }
        embeddingState = .notDownloaded
        await refreshStats()
        if store != nil {
            runBackground { [weak self] in
                guard let self else { return }
                await self.indexer?.indexNaturalLanguage()
            }
        }
    }

    func unloadEmbeddingModel() async {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        await embedding.unload()
        cache.removeAll()
        embeddingState =
            MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
            ? .downloaded : .notDownloaded
    }
}
