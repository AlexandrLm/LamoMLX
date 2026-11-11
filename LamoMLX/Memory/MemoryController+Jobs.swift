import Foundation

extension MemoryController {
    // MARK: - Jobs

    func resumePendingJobs() {
        guard store != nil else { return }
        Task { [weak self] in
            guard let self, let store = self.store else { return }
            _ = try? await store.resetRunningJobs()
            self.drainJobs()
        }
    }

    func drainJobs() {
        guard jobTask == nil, store != nil else { return }
        jobTask = Task { [weak self] in
            await self?.runJobs()
            guard let self else { return }
            self.jobTask = nil
            guard !Task.isCancelled else { return }
            if let store = self.store,
                (try? await store.pendingJobCount()) ?? 0 > 0
            {
                self.drainJobs()
            }
        }
    }

    private func runJobs() async {
        guard let store else { return }
        while !Task.isCancelled {
            let generation = self.generation
            guard let job = try? await store.nextJob() else { break }
            guard generation == self.generation else { return }
            do {
                switch job.kind {
                case .extraction:
                    try await runExtraction(
                        job, store: store, expectedGeneration: generation)
                case .embeddingBuild:
                    await indexer?.indexMemories(allowLoad: true)
                    await indexer?.indexChunks(allowLoad: true)
                    await indexer?.indexNaturalLanguage()
                }
                guard generation == self.generation else { return }
                try await store.finishJob(job.id)
            } catch is CancellationError {
                _ = try? await store.requeueJob(job.id)
                break
            } catch InferenceError.notLoaded {
                // The chat model is not loaded yet. Keep the job pending and
                // resume after `handleEngineReady`.
                _ = try? await store.requeueJob(job.id)
                break
            } catch {
                _ = try? await store.failJob(job.id)
            }
        }
        await refreshStats()
    }

    private func runExtraction(
        _ job: MemoryJob, store: MemoryStore, expectedGeneration: Int
    ) async throws {
        guard isCurrent(expectedGeneration) else { return }
        guard let data = job.payload.data(using: .utf8),
            let payload = try? JSONDecoder().decode(
                MemoryExtractionJobPayload.self, from: data)
        else { return }
        // Decoding the whole history (base64 images included) is heavy and
        // used to run on the main actor for every extraction job. Only the
        // selected messages and the quote map come back to this actor.
        let historyStore = self.historyStore
        let conversationID = payload.conversationID
        let messageIDs = payload.messageIDs
        let prepared = await Task.detached(priority: .utility) {
            Self.extractionInput(
                store: historyStore,
                conversationID: conversationID,
                messageIDs: messageIDs)
        }.value
        guard let prepared else { return }
        guard !deletedConversations.contains(conversationID) else { return }
        activeExtractionConversationID = conversationID
        defer {
            if activeExtractionConversationID == conversationID {
                activeExtractionConversationID = nil
            }
        }
        try Task.checkCancellation()
        let metrics = self.metrics
        Task { await metrics.inc("extraction.job.started") }
        let restored = prepared.messages
        let messageIDsByQuote = prepared.messageIDsByQuote
        let candidates = try await MemoryExtractor(engine: engine).extract(from: restored)
        await save(
            candidates,
            conversationID: conversationID,
            messageIDsByQuote: messageIDsByQuote,
            expectedGeneration: expectedGeneration)
    }
}
