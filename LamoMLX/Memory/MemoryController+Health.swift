import Foundation

extension MemoryController {
    // MARK: - Health

    /// Snapshot for the settings screen. The last search is kept on the facade
    /// so the tool's retrieval mode can be inspected without replaying it.
    func health() async -> MemoryHealth {
        guard let store else { return .unavailable }

        var stale = 0
        if let space = try? await store.activeSpace(
            for: .embeddingGemma,
            modelID: settings.embeddingModelID,
            dim: MemorySettings.embeddingDimension)
        {
            stale += (try? await store.staleVectorCount(space: space)) ?? 0
        }
        var hasNaturalLanguageSpace = false
        if !isPrimaryEmbeddingAvailable {
            for model in NaturalLanguageEmbedder.availableModels() {
                guard let space = try? await store.activeSpace(
                    for: .naturalLanguage,
                    modelID: model.id,
                    dim: model.dimension,
                    version: NaturalLanguageEmbedder.spaceVersion)
                else { continue }
                hasNaturalLanguageSpace = true
                stale += (try? await store.staleVectorCount(space: space)) ?? 0
            }
        }

        let mode: MemoryEmbeddingMode
        if isPrimaryEmbeddingAvailable {
            mode = embeddingState == .ready ? .embeddingGemma : .keywordOnly
        } else {
            mode = hasNaturalLanguageSpace ? .naturalLanguage : .keywordOnly
        }
        let current = (try? await store.stats()) ?? stats
        return MemoryHealth(
            storeAvailable: true,
            embeddingMode: mode,
            keywordReason: mode == .keywordOnly ? .from(embeddingState) : nil,
            staleVectors: stale,
            pendingJobs: current.pendingJobs,
            failedJobs: current.failedJobs,
            lastSearch: lastSearchDiagnostics)
    }

    // MARK: - UI reads

    func refreshStats() async {
        guard let store else { return }
        stats = (try? await store.stats()) ?? stats
    }

    func memories(
        search: String = "",
        kind: MemoryKind? = nil,
        status: MemoryStatus? = nil,
        needsReview: Bool? = nil,
        pinned: Bool? = nil,
        limit: Int = 500,
        offset: Int = 0
    ) async -> [MemoryItem] {
        guard let store else { return [] }
        return (try? await store.memories(
            search: search, kind: kind, status: status,
            needsReview: needsReview, pinned: pinned,
            limit: limit, offset: offset)) ?? []
    }

    func sources(for memoryID: UUID) async -> [MemorySource] {
        guard let store else { return [] }
        return (try? await store.sources(for: memoryID)) ?? []
    }

    func update(_ item: MemoryItem) async {
        guard let store else { return }
        var updated = item
        updated.text = MemoryPrivacyFilter.sanitize(item.text) ?? item.text
        updated.normalizedText = MemoryTextNormalizer.normalize(updated.text)
        updated.updatedAt = Date()
        // The old vector describes the old text. Drop it first, then let the
        // normal indexer rebuild only this missing memory.
        _ = try? await store.deleteEmbeddings(memoryID: updated.id)
        _ = try? await store.update(updated)
        await indexer?.indexMemories(allowLoad: false)
        await indexer?.indexNaturalLanguage(memoryIDs: [updated.id])
        await refreshStats()
    }

    func delete(id: UUID) async {
        guard let store else { return }
        // Deleting by hand is a deliberate signal. Remember the text so a
        // later extraction of the same chat cannot recreate the fact.
        _ = try? await store.delete(id: id, rememberDeletion: true)
        await refreshStats()
    }

    func setPinned(_ pinned: Bool, id: UUID) async {
        guard let store else { return }
        _ = try? await store.setPinned(pinned, id: id)
        await refreshStats()
    }

    /// Clears the review flag without touching the text or its vectors.
    func markReviewed(id: UUID) async {
        guard let store else { return }
        _ = try? await store.setNeedsReview(false, id: id)
        await refreshStats()
    }

    func removeConversationSources(conversationID: UUID) async -> Int {
        guard let store else { return 0 }
        await cancelActiveExtraction(for: conversationID)
        let deleted = (try? await store.removeSources(conversationID: conversationID)) ?? 0
        await refreshStats()
        return deleted
    }
}
import Foundation

/// Observable health summary for the memory settings screen. It is a snapshot:
/// callers refresh it instead of observing database internals.
nonisolated struct MemoryHealth: Equatable, Sendable {
    var storeAvailable: Bool
    var embeddingMode: MemoryEmbeddingMode
    var keywordReason: MemoryKeywordReason? = nil
    var staleVectors: Int
    var pendingJobs: Int
    var failedJobs: Int
    var lastSearch: MemorySearchDiagnostics?

    static let unavailable = MemoryHealth(
        storeAvailable: false,
        embeddingMode: .unavailable,
        staleVectors: 0,
        pendingJobs: 0,
        failedJobs: 0,
        lastSearch: nil)
}
