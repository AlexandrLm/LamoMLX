import Foundation

extension MemoryController {
    // MARK: - Extraction

    /// Queues one fact-extraction pass after a successful answer. The job only
    /// inserts rows; it never feeds the transcript or the next prompt.
    func enqueueExtraction(conversationID: UUID, messages: [ChatMessage]) {
        guard store != nil, !deletedConversations.contains(conversationID),
            let job = extractionScheduler.job(
                conversationID: conversationID, messages: messages)
        else { return }
        runBackground { [weak self] in
            guard let self, let store = self.store, !Task.isCancelled else { return }
            _ = try? await store.enqueue(job)
            self.drainJobs()
        }
    }

    // MARK: - Saving candidates

    /// Reads the stored conversation off the main actor and selects the
    /// messages the extraction pass needs.
    nonisolated static func extractionInput(
        store: ChatHistoryStore,
        conversationID: UUID,
        messageIDs: [UUID]
    ) -> [ChatMessage]? {
        guard let messages = store.loadTextMessages(conversationID: conversationID)
        else { return nil }

        var byID: [UUID: TextOnlyChatMessage] = [:]
        for message in messages {
            if let id = message.id { byID[id] = message }
        }
        var selected = messageIDs.compactMap { byID[$0] }.filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if selected.isEmpty {
            // Mirror the scheduler: blank placeholders would otherwise take
            // slots from real turns.
            let relevant = messages.filter {
                !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            selected = Array(relevant.suffix(6))
        }
        return selected.map { message in
            ChatMessage(
                id: message.id ?? UUID(),
                role: message.role == "user" ? .user : .assistant,
                text: message.text)
        }
    }

    func save(
        _ candidates: [MemoryExtractionCandidate],
        conversationID: UUID?,
        messageIDsByQuote: [String: UUID] = [:],
        droppedForQuote: Int = 0,
        expectedGeneration: Int? = nil
    ) async {
        guard !Task.isCancelled, let store, !candidates.isEmpty || droppedForQuote > 0
        else { return }
        let generation = expectedGeneration ?? self.generation
        guard isCurrent(generation) else { return }
        if let conversationID, deletedConversations.contains(conversationID) {
            return
        }

        let accepted = candidates.filter { candidate in
            ![
                candidate.text, candidate.quote, candidate.subject, candidate.predicate,
                candidate.object,
            ].contains(where: MemoryPrivacyFilter.isSensitive)
        }
        let droppedForPrivacy = candidates.count - accepted.count
        guard !accepted.isEmpty else {
            recordExtractionMetrics(
                candidates: candidates.count + droppedForQuote,
                droppedForQuote: droppedForQuote,
                droppedForPrivacy: droppedForPrivacy,
                tombstoned: 0,
                duplicates: 0, saved: 0)
            return
        }
        var changedMemoryIDs: [UUID] = []
        var tombstonedCandidates = 0
        var duplicateCandidates = 0
        var savedCandidates = 0

        let primarySpace = try? await store.activeSpace(
            for: .embeddingGemma,
            modelID: settings.embeddingModelID,
            dim: MemorySettings.embeddingDimension)

        // Extraction must not load the 600–700 MB encoder in the background.
        // Facts are written immediately; vectors appear when the model is
        // already ready or after an explicit rebuild.
        var existingVectors: [UUID: [Float]] = [:]
        if let primarySpace, embeddingState == .ready {
            existingVectors = (try? await store.activeEmbeddings(space: primarySpace)) ?? [:]
        }

        var candidateVectors: [[Float]?] = Array(repeating: nil, count: accepted.count)
        if let primarySpace, embeddingState == .ready {
            if let vectors = try? await embedding.embed(
                accepted.map(\.text), as: .document, dimension: primarySpace.dim)
            {
                candidateVectors = vectors.map { Optional($0) }
            }
        }

        for (index, candidate) in accepted.enumerated() {
            if let conversationID, deletedConversations.contains(conversationID) {
                return
            }
            guard isCurrent(generation) else { return }
            var item = MemoryItem(
                kind: candidate.kind,
                text: candidate.text,
                subject: normalizedField(candidate.subject),
                predicate: normalizedField(candidate.predicate),
                object: normalizedField(candidate.object),
                tags: tags(for: candidate),
                conversationID: conversationID,
                importance: min(max(candidate.importance, 0), 1),
                confidence: min(max(candidate.confidence, 0), 1),
                needsReview: candidate.confidence < 0.5)
            let vector = candidateVectors[index]

            // A manually deleted fact stays forgotten even when the same
            // sentence is extracted again.
            let tombstoneKey = MemoryContentHash.hash(item.normalizedText)
            if (try? await store.isTombstoned(tombstoneKey)) == true {
                tombstonedCandidates += 1
                continue
            }

            let exact = (try? await store.memory(normalizedText: item.normalizedText)) ?? nil
            if exact?.status == .active { duplicateCandidates += 1 }
            let structured: MemoryItem?
            if let key = item.structuredKey {
                structured =
                    (try? await store.memory(structuredKey: key, excluding: item.id)) ?? nil
            } else {
                structured = nil
            }
            let closest = closestMemory(
                to: vector, excluding: [exact?.id, structured?.id].compactMap { $0 },
                vectors: existingVectors)

            let decision = MemoryConsolidator.decide(
                candidate: item, exact: exact, structured: structured, closest: closest)
            var source = MemorySource(
                memoryID: item.id,
                conversationID: conversationID,
                messageID: candidate.sourceMessageID ?? messageIDsByQuote[candidate.quote]
                    ?? messageIDsByQuote[MemoryTextNormalizer.normalize(candidate.quote)],
                quote: candidate.quote)

            if case .insertNeedsReview = decision {
                item.needsReview = true
            }
            if case .merge(let existingID) = decision {
                guard var existing = try? await store.memory(id: existingID) else { continue }
                existing.text = MemoryConsolidator.mergedText(existing, item)
                existing.normalizedText = MemoryTextNormalizer.normalize(existing.text)
                existing.tags = MemoryConsolidator.mergedTags(existing, item)
                existing.importance = max(existing.importance, item.importance)
                existing.confidence = max(existing.confidence, item.confidence)
                existing.updatedAt = Date()
                item = existing
                source.memoryID = existingID
            }
            guard isCurrent(generation) else { return }

            let write = try? await store.saveExtracted(
                item, source: source, decision: decision,
                tombstoneKey: tombstoneKey, refreshCounts: false)
            if write == .tombstoned {
                tombstonedCandidates += 1
            }
            guard write == .stored else { continue }
            changedMemoryIDs.append(item.id)
            if case .merge = decision {
                // The candidate vector describes the shorter candidate text, not
                // the merged sentence. Do not label it with the merged text's
                // content hash; the indexer re-embeds the merged memory.
                existingVectors.removeValue(forKey: item.id)
                continue
            }
            savedCandidates += 1
            if let primarySpace, let vector {
                _ = try? await store.storeEmbedding(
                    memoryID: item.id, space: primarySpace, vector: vector)
                existingVectors[item.id] = vector
            }
        }

        guard isCurrent(generation) else { return }
        try? await store.refreshSpaceCounts()
        await indexer?.indexMemories(allowLoad: false)
        await indexer?.indexNaturalLanguage(memoryIDs: changedMemoryIDs)

        await enforceLimit(store: store)
        recordExtractionMetrics(
            candidates: candidates.count + droppedForQuote,
            droppedForQuote: droppedForQuote,
            droppedForPrivacy: droppedForPrivacy,
            tombstoned: tombstonedCandidates,
            duplicates: duplicateCandidates,
            saved: savedCandidates)
        await refreshStats()
    }

    private func recordExtractionMetrics(
        candidates: Int,
        droppedForQuote: Int,
        droppedForPrivacy: Int,
        tombstoned: Int,
        duplicates: Int,
        saved: Int
    ) {
        let metrics = self.metrics
        Task {
            await metrics.recordExtraction(
                candidates: candidates,
                droppedForQuote: droppedForQuote,
                droppedForPrivacy: droppedForPrivacy,
                tombstoned: tombstoned,
                duplicates: duplicates,
                saved: saved)
        }
    }

    private func closestMemory(
        to vector: [Float]?, excluding ids: [UUID], vectors: [UUID: [Float]]
    ) -> (id: UUID, cosine: Float)? {
        guard let vector else { return nil }
        var bestID: UUID?
        var bestCosine: Float = -1
        for (id, existing) in vectors where !ids.contains(id) {
            guard existing.count == vector.count else { continue }
            let cosine = MemoryVectorCodec.cosine(vector, existing)
            if cosine > bestCosine {
                bestCosine = cosine
                bestID = id
            }
        }
        guard let bestID else { return nil }
        return (bestID, bestCosine)
    }

    private func normalizedField(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func tags(for candidate: MemoryExtractionCandidate) -> [String] {
        let subject = candidate.subject.lowercased()
        if subject.contains("пользователь") || subject == "user" || subject == "я" {
            return ["profile"]
        }
        return []
    }
}
