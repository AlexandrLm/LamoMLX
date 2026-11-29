import Foundation

extension MemoryController {
    // MARK: - Conversation index

    /// Indexes the last successful exchange without an LLM. Every chat is
    /// stored, regardless of any former per-chat switch.
    func indexTurn(conversationID: UUID, messages: [ChatMessage]) {
        let chunk = ConversationChunkBuilder.liveChunk(
            conversationID: conversationID, messages: messages)
        guard let chunk else { return }
        runBackground { [weak self] in
            guard let self, let store = self.store, !Task.isCancelled,
                !self.deletedConversations.contains(conversationID)
            else { return }
            let inserted = (try? await store.insertChunk(chunk)) ?? false
            if inserted {
                if self.deletedConversations.contains(conversationID) {
                    try? await store.deleteChunks(conversationID: conversationID)
                    return
                }
                // Do not load the 600–700 MB encoder just because a turn
                // finished. Vectors are updated only when the model is already
                // ready; an explicit rebuild loads it otherwise.
                await self.indexer?.indexChunks(allowLoad: false)
                await self.indexer?.indexNaturalLanguage(chunkIDs: [chunk.id])
            }
            self.scheduleStatsRefresh()
        }
    }

    /// Removes the derived dialogue index. The chat deletion flow also
    /// removes its sources and deletes facts that have no remaining sources.
    func removeConversationChunks(conversationID: UUID) async {
        guard let store else { return }
        await cancelActiveExtraction(for: conversationID)
        try? await store.deleteChunks(conversationID: conversationID)
        await refreshStats()
    }

    /// A retry replaces the assistant answer, so the old excerpt must not stay
    /// searchable.
    func removeTurnChunk(conversationID: UUID, messageIndex: Int) {
        guard let store, !isClearing else { return }
        runBackground { [weak self] in
            guard !Task.isCancelled else { return }
            try? await store.deleteChunks(
                conversationID: conversationID, containingMessageIndex: messageIndex)
            self?.scheduleStatsRefresh()
        }
    }

    /// Builds the raw-dialogue index for every saved conversation. No LLM
    /// calls; message chunks are deterministic and idempotent.
    @discardableResult
    func backfillHistory(force: Bool = false) async -> Int {
        guard let store, !backfillInFlight else { return 0 }
        backfillInFlight = true
        defer { backfillInFlight = false }
        let previousWorking = isWorking
        if force { isWorking = true }
        defer {
            if force { isWorking = previousWorking }
        }

        let historyStore = self.historyStore
        let conversations = await Task.detached(priority: .utility) {
            historyStore.load()
        }.value
        let generation = self.generation
        var inserted: [UUID] = []
        for conversation in conversations {
            guard generation == self.generation, !Task.isCancelled else { break }
            guard !deletedConversations.contains(conversation.id) else { continue }
            if force {
                // A forced rebuild starts from a clean slate for this chat so
                // excerpts of deleted or edited messages cannot survive.
                try? await store.deleteChunks(conversationID: conversation.id)
            }
            let start =
                force
                ? 0
                : ((try? await store.indexState(conversationID: conversation.id)) ?? 0)
            guard conversation.messages.count > start else { continue }
            let result = ConversationChunkBuilder.storedChunks(
                for: conversation, startingAt: start, limit: 5_000)
            do {
                guard generation == self.generation, !Task.isCancelled else { break }
                let ids = try await store.insertChunks(result.chunks)
                inserted.append(contentsOf: ids)
                if deletedConversations.contains(conversation.id) {
                    try? await store.deleteChunks(conversationID: conversation.id)
                    continue
                }
                if result.processedCount > start {
                    try await store.setIndexState(
                        conversationID: conversation.id,
                        processedCount: result.processedCount)
                }
            } catch {
                log(error)
            }
        }
        if !inserted.isEmpty, generation == self.generation {
            await indexer?.indexChunks(allowLoad: force)
            await indexer?.indexNaturalLanguage(chunkIDs: inserted)
        }
        await refreshStats()
        return inserted.count
    }
}
