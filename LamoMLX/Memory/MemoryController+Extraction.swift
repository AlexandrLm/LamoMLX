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

    /// Stores every extracted fact and its embedding. There is no review or
    /// prompt path: duplicates are still consolidated so repeated facts do not
    /// fill the database.
    /// Reads the stored conversation off the main actor and keeps only what
    /// the extraction pass needs: the selected messages and the quote-to-id
    /// map used for provenance.
    nonisolated static func extractionInput(
        store: ChatHistoryStore,
        conversationID: UUID,
        messageIDs: [UUID]
    ) -> (messages: [ChatMessage], messageIDsByQuote: [String: UUID])? {
        guard let stored = store.load().first(where: { $0.id == conversationID })
        else { return nil }

        var byID: [UUID: StoredChatMessage] = [:]
        for message in stored.messages {
            if let id = message.id { byID[id] = message }
        }
        var selected = messageIDs.compactMap { byID[$0] }
        if selected.isEmpty {
            selected = Array(stored.messages.suffix(6))
        }
        let restored = selected.map { message in
            ChatMessage(
                id: message.id ?? UUID(),
                role: message.role == "user" ? .user : .assistant,
                text: message.text)
        }
        var messageIDsByQuote: [String: UUID] = [:]
        for message in restored {
            let text = message.text
            guard !text.isEmpty else { continue }
            messageIDsByQuote[text] = message.id
            messageIDsByQuote[MemoryTextNormalizer.normalize(text)] = message.id
        }
        return (restored, messageIDsByQuote)
    }

    func save(
        _ candidates: [MemoryExtractionCandidate],
        conversationID: UUID?,
        messageIDsByQuote: [String: UUID] = [:],
        expectedGeneration: Int? = nil
    ) async {
        guard !Task.isCancelled, let store, !candidates.isEmpty else { return }
        let generation = expectedGeneration ?? self.generation
        guard isCurrent(generation) else { return }
        if let conversationID, deletedConversations.contains(conversationID) {
            return
        }

        let accepted = candidates.filter { candidate in
            !MemoryPrivacyFilter.isSensitive(candidate.text)
        }
        let droppedForPrivacy = candidates.count - accepted.count
        guard !accepted.isEmpty else {
            recordExtractionMetrics(
                candidates: candidates.count,
                droppedForPrivacy: droppedForPrivacy,
                duplicates: 0, saved: 0)
            return
        }
        var changedMemoryIDs: [UUID] = []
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
            let source = MemorySource(
                memoryID: item.id,
                conversationID: conversationID,
                messageID: messageIDsByQuote[candidate.quote]
                    ?? messageIDsByQuote[MemoryTextNormalizer.normalize(candidate.quote)],
                quote: candidate.quote)

            guard isCurrent(generation) else { return }
            switch decision {
            case .insert, .insertNeedsReview:
                if case .insertNeedsReview = decision { item.needsReview = true }
                _ = try? await store.insert(item, sources: [source])
                changedMemoryIDs.append(item.id)
                savedCandidates += 1
                if let primarySpace, let vector {
                    _ = try? await store.storeEmbedding(
                        memoryID: item.id, space: primarySpace, vector: vector)
                    existingVectors[item.id] = vector
                }
            case .merge(let existingID):
                guard var existing = try? await store.memory(id: existingID) else { continue }
                guard isCurrent(generation) else { return }
                existing.text = MemoryConsolidator.mergedText(existing, item)
                existing.normalizedText = MemoryTextNormalizer.normalize(existing.text)
                existing.tags = MemoryConsolidator.mergedTags(existing, item)
                existing.importance = max(existing.importance, item.importance)
                existing.confidence = max(existing.confidence, item.confidence)
                existing.updatedAt = Date()
                _ = try? await store.update(existing)
                changedMemoryIDs.append(existingID)
                var mergedSource = source
                mergedSource.memoryID = existingID
                _ = try? await store.addSource(mergedSource)
                // The candidate vector describes the shorter candidate text, not
                // the merged sentence. Do not label it with the merged text's
                // content hash; the indexer re-embeds the merged memory.
                existingVectors.removeValue(forKey: existingID)
            case .supersede(let existingID):
                guard isCurrent(generation) else { return }
                _ = try? await store.setStatus(
                    .superseded, id: existingID, supersededBy: item.id)
                _ = try? await store.insert(item, sources: [source])
                changedMemoryIDs.append(item.id)
                savedCandidates += 1
                if let primarySpace, let vector {
                    _ = try? await store.storeEmbedding(
                        memoryID: item.id, space: primarySpace, vector: vector)
                    existingVectors[item.id] = vector
                }
            }
        }

        guard isCurrent(generation) else { return }
        try? await store.refreshSpaceCounts()
        await indexer?.indexMemories(allowLoad: false)
        await indexer?.indexNaturalLanguage(memoryIDs: changedMemoryIDs)

        await enforceLimit(store: store)
        recordExtractionMetrics(
            candidates: candidates.count,
            droppedForPrivacy: droppedForPrivacy,
            duplicates: duplicateCandidates,
            saved: savedCandidates)
        await refreshStats()
    }

    private func recordExtractionMetrics(
        candidates: Int,
        droppedForPrivacy: Int,
        duplicates: Int,
        saved: Int
    ) {
        let metrics = self.metrics
        Task {
            await metrics.recordExtraction(
                candidates: candidates,
                droppedForPrivacy: droppedForPrivacy,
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
