import Foundation

extension MemoryController {
    func clearAll() async {
        guard let store else { return }
        isClearing = true
        defer { isClearing = false }
        generation &+= 1
        jobTask?.cancel()
        jobTask = nil
        // Wait for indexing that already started, then wipe. Without this
        // barrier a suspended insert would run after `deleteAll` and bring
        // back a piece of the history the user just deleted.
        await stopBackgroundWork()
        do {
            try await store.deleteAll()
            deletedConversations.removeAll()
            extractionScheduler.resetAll()
            cache.removeAll()
            await embedding.unload()
            await naturalLanguage.unload()
            embeddingState =
                MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
                ? .downloaded : .notDownloaded
            await refreshStats()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Consolidation

    /// Archives expired and stale entries, then trims provenance. Runs at most
    /// once a day unless the UI explicitly asks for it.
    func consolidateIfNeeded(force: Bool = false) async {
        guard let store else { return }
        let key = "memoryConsolidation.v1"
        let last = UserDefaults.standard.object(forKey: key) as? Date
        if !force, let last, last > Date().addingTimeInterval(-86_400) {
            return
        }
        UserDefaults.standard.set(Date(), forKey: key)
        try? await store.archiveExpired()
        if settings.retentionDays > 0 {
            let cutoff = Date().addingTimeInterval(
                -Double(settings.retentionDays) * 86_400)
            try? await store.archiveEpisodic(olderThan: cutoff)
        }
        let semanticCutoff = Date().addingTimeInterval(-365 * 86_400)
        try? await store.archiveStaleSemantic(olderThan: semanticCutoff)
        try? await store.pruneSources(perMemory: 5)
        await refreshStats()
    }

    // MARK: - Indexes

    /// Explicit reindex request from the memory screen. Fills whatever is
    /// missing in the current space; a changed model/dimension starts a new
    /// building space and switches only after it is complete.
    func rebuildEmbeddingIndex() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        await indexer?.indexMemories(allowLoad: true)
        await indexer?.indexChunks(allowLoad: true)
        await indexer?.indexNaturalLanguage()
        await refreshStats()
    }

    /// Deletes every stored vector — including spaces retired by an older
    /// model or dimension — and builds the index from scratch. This is the
    /// recovery path for a corrupt or outdated index; `rebuildEmbeddingIndex`
    /// would only fill gaps in the current space.
    func recreateEmbeddingIndex() async {
        guard let store, !isWorking else { return }
        guard MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
        else { return }
        isWorking = true
        defer { isWorking = false }

        do {
            try await store.deleteEmbeddings(provider: .embeddingGemma)
            try await store.deleteEmbeddings(provider: .naturalLanguage)
            cache.removeAll()
        } catch {
            log(error)
            return
        }

        await indexer?.indexMemories(allowLoad: true)
        await indexer?.indexChunks(allowLoad: true)
        await indexer?.indexNaturalLanguage()
        await refreshStats()
    }

    func markPrimaryEmbeddingReady() {
        embeddingState = .ready
        scheduleIdleUnload()
    }

    func enforceLimit(store: MemoryStore) async {
        guard let count = try? await store.activeCount(),
            count > settings.maxActiveMemories
        else { return }
        let active = (try? await store.activeMemories(limit: 5_000)) ?? []
        let now = Date()
        let scored = active.filter { !$0.userPinned && !$0.needsReview }.sorted {
            prior($0, now: now) < prior($1, now: now)
        }
        let overflow = count - settings.maxActiveMemories
        _ = try? await store.archive(ids: scored.prefix(overflow).map(\.id))
    }

    private func prior(_ memory: MemoryItem, now: Date) -> Double {
        let age = max(0, now.timeIntervalSince(memory.updatedAt) / 86_400)
        let halfLife: Double = memory.kind == .episodic ? 30 : 180
        return 0.6 * memory.importance + 0.4 * memory.confidence + 0.1 * exp(-age / halfLife)
    }
}
