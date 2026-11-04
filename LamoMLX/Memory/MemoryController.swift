import Foundation
import HuggingFace
import Observation

/// Public facade used by `ChatModel` and the memory screens. Every database
/// or embedding failure degrades to an answer without memory; it never blocks
/// the chat.
@MainActor
@Observable
final class MemoryController {
    enum EmbeddingState: Equatable, Sendable {
        case unavailable
        case notDownloaded
        case downloaded
        case loading
        case ready
        case failed(String)
    }

    struct PendingConfirmation: Identifiable, Equatable, Sendable {
        let id = UUID()
        var text: String
        var conversationID: UUID?
        var messageID: UUID?
        var reason: String
    }

    var settings: MemorySettings {
        didSet { settings.save() }
    }
    var stats = MemoryStats()
    var embeddingState: EmbeddingState = .unavailable
    var embeddingDownloadProgress: Double?
    var pendingConfirmation: PendingConfirmation?
    var pendingForget: [MemoryItem] = []
    var pendingClearAll = false
    var lastError: String?
    var isWorking = false

    @ObservationIgnored private let engine: any InferenceEngineProtocol
    @ObservationIgnored private let historyStore: ChatHistoryStore
    @ObservationIgnored private let store: MemoryStore?
    @ObservationIgnored private let embedding = MemoryEmbeddingService()
    @ObservationIgnored private let cache = MemoryEmbeddingCache()
    @ObservationIgnored private var jobTask: Task<Void, Never>?
    @ObservationIgnored private var idleUnloadTask: Task<Void, Never>?
    @ObservationIgnored private var prepareTask: Task<Void, Never>?
    #if os(macOS)
        @ObservationIgnored private var memoryPressureSource: DispatchSourceMemoryPressure?
    #endif

    private let retrievalTimeout: Duration = .milliseconds(300)
    private let idleUnloadDelay: Duration = .seconds(75)

    init(
        engine: any InferenceEngineProtocol,
        historyStore: ChatHistoryStore,
        settings: MemorySettings = .load()
    ) {
        self.engine = engine
        self.historyStore = historyStore
        self.settings = settings.sanitized()
        self.store = try? MemoryStore(directory: historyStore.directory)

        if store == nil {
            embeddingState = .unavailable
            lastError = "Не удалось открыть базу памяти."
        } else if MemoryEmbeddingService.isDownloaded(
            modelID: self.settings.embeddingModelID)
        {
            embeddingState = .downloaded
        } else {
            embeddingState = .notDownloaded
        }

        #if os(macOS)
            let source = DispatchSource.makeMemoryPressureSource(
                eventMask: [.warning, .critical], queue: .main)
            source.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleMemoryPressure()
                }
            }
            source.resume()
            memoryPressureSource = source
        #endif

        Task { [weak self] in
            await self?.refreshStats()
            self?.resumePendingJobs()
        }
    }

    deinit {
        #if os(macOS)
            memoryPressureSource?.cancel()
        #endif
    }

    // MARK: - Availability

    var isAvailable: Bool { store != nil }
    var isEnabled: Bool { settings.isEnabled && store != nil }
    func isEnabled(for conversation: StoredConversation?) -> Bool {
        settings.isEnabled(for: conversation)
    }

    func updateSettings(_ newValue: MemorySettings) {
        let previous = settings
        settings = newValue.sanitized()
        if settings.isEnabled, settings.semanticRetrieval,
            !previous.isEnabled || !previous.semanticRetrieval
        {
            prepareEmbeddingsInBackground()
        }
        if !settings.isEnabled {
            cache.removeAll()
            idleUnloadTask?.cancel()
            idleUnloadTask = nil
            Task { await embedding.unload() }
        }
        if settings.isEnabled,
            !previous.isEnabled
                || previous.embeddingModelID != settings.embeddingModelID
                || previous.embeddingDimensions != settings.embeddingDimensions
        {
            scheduleEmbeddingBuild()
        }
        if previous.retentionDays != settings.retentionDays {
            Task { [weak self] in
                await self?.consolidateIfNeeded(force: true)
            }
        }
    }

    private func scheduleEmbeddingBuild() {
        guard let store else { return }
        let job = MemoryJob(kind: .embeddingBuild, payload: #"{"reason":"settings"}"#)
        Task { [weak self] in
            guard let self else { return }
            _ = try? await store.enqueue(job)
            self.drainJobs()
        }
    }

    // MARK: - Lifecycle

    /// Called after the chat model becomes ready. Loading the embedder is
    /// deferred until the user actually has memory enabled.
    func handleEngineReady() {
        guard isEnabled else { return }
        resumePendingJobs()
        prepareEmbeddingsInBackground()
        Task { [weak self] in
            await self?.consolidateIfNeeded()
        }
    }

    func handleSceneActive() {
        resumePendingJobs()
    }

    func handleMemoryPressure() {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        prepareTask?.cancel()
        prepareTask = nil
        Task { await embedding.handleMemoryPressure() }
        cache.removeAll()
        embeddingState =
            MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
            ? .downloaded : .notDownloaded
    }

    private func prepareEmbeddingsInBackground() {
        guard settings.semanticRetrieval, embeddingState != .ready else { return }
        prepareTask?.cancel()
        prepareTask = Task { [weak self] in
            await self?.loadEmbedderIfPossible()
        }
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

    private func scheduleIdleUnload() {
        idleUnloadTask?.cancel()
        idleUnloadTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.idleUnloadDelay)
            guard !Task.isCancelled else { return }
            await self.embedding.unload()
            self.embeddingState =
                MemoryEmbeddingService.isDownloaded(modelID: self.settings.embeddingModelID)
                ? .downloaded : .notDownloaded
        }
    }

    func downloadEmbeddingModel() async {
        guard !MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID) else {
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

    /// Removes the downloaded checkpoint and its vectors. Memories themselves
    /// survive and stay searchable through FTS5/NaturalLanguage.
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
        }
        embeddingState = .notDownloaded
        await refreshStats()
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

    // MARK: - Retrieval

    /// Builds the ephemeral memory block for the next prompt. Returns nil when
    /// memory is off, the query is too short, or retrieval misses its deadline.
    func contextBlock(
        for query: String,
        conversationID: UUID?,
        enabled: Bool,
        contextTokenLimit: Int
    ) async -> String? {
        guard enabled, isEnabled, store != nil,
            MemoryQueryAnalyzer.shouldSearch(query)
        else { return nil }

        let operation: @MainActor () async -> String? = { [weak self] in
            guard let self, let store = self.store else { return nil }
            do {
                guard try await store.activeCount() > 0 else { return nil }
                let budget = min(
                    self.settings.retrievalTokenBudget,
                    max(120, contextTokenLimit / 10))
                let ranked = try await self.retrieve(
                    query: query, store: store, budget: budget)
                guard !ranked.isEmpty else { return nil }
                let ids = ranked.prefix(6).map(\.memory.id)
                _ = try? await store.markAccessed(Array(ids))
                return MemoryContextBuilder.build(ranked, budgetTokens: budget)
            } catch {
                self.log(error)
                return nil
            }
        }

        return await withTimeout(operation)
    }

    private func retrieve(
        query: String, store: MemoryStore, budget: Int
    ) async throws -> [RankedMemory] {
        let active = try await store.activeMemories(limit: 5_000)
        guard !active.isEmpty else { return [] }
        let ftsHits = try await store.searchFTS(query, limit: 200)
        let keywordScores = Dictionary(
            uniqueKeysWithValues: ftsHits.map { ($0.memory.id, $0.rawBM25) })

        if settings.semanticRetrieval,
            let space = try await store.activeSpace(
                for: .embeddingGemma,
                modelID: settings.embeddingModelID,
                dim: settings.embeddingDimensions)
        {
            if embeddingState != .ready {
                await loadEmbedderIfPossible()
            }
            if embeddingState == .ready {
                do {
                    let vector = try await cachedQueryVector(
                        query, space: space, kind: .embeddingGemma)
                    let vectors = try await store.activeEmbeddings(space: space)
                    touchEmbedding()
                    return MemoryRanker().rank(
                        query: query,
                        memories: active,
                        vectors: vectors,
                        queryVector: vector,
                        keywordScores: keywordScores,
                        mode: .embeddingGemma)
                } catch {
                    log(error)
                }
            }
        }

        if settings.naturalLanguageFallback,
            let embedder = NaturalLanguageEmbedder.make(for: query),
            let space = try await store.activeSpace(
                for: .naturalLanguage,
                modelID: embedder.modelID,
                dim: embedder.dimension),
            let queryVector = embedder.embed(query)
        {
            let vectors = try await store.activeEmbeddings(space: space)
            return MemoryRanker().rank(
                query: query,
                memories: active,
                vectors: vectors,
                queryVector: queryVector,
                keywordScores: keywordScores,
                mode: .naturalLanguage)
        }

        return MemoryRanker().rank(
            query: query,
            memories: active,
            vectors: [:],
            queryVector: nil,
            keywordScores: keywordScores,
            mode: .keywordOnly)
    }

    private func cachedQueryVector(
        _ query: String, space: MemoryEmbeddingSpace, kind: MemoryEmbeddingProviderID
    ) async throws -> [Float] {
        let key = MemoryEmbeddingCache.key(
            provider: kind, modelID: space.modelID, dim: space.dim,
            version: space.version, kind: .query, text: query)
        if let cached = cache.value(for: key) { return cached }
        let vectors = try await embedding.embed(
            [query], as: .query, dimension: space.dim)
        guard let vector = vectors.first else {
            throw MemoryError.invalidEmbedding("empty query embedding")
        }
        cache.insert(vector, for: key)
        return vector
    }

    private func touchEmbedding() {
        embeddingState = .ready
        scheduleIdleUnload()
    }

    // MARK: - Extraction

    func enqueueExtraction(conversationID: UUID, messages: [ChatMessage]) {
        guard isEnabled, settings.autoExtraction, store != nil else { return }
        let relevant = messages.filter { message in
            !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard relevant.contains(where: { $0.role == .user }),
            relevant.contains(where: { $0.role == .assistant })
        else { return }

        let payload = MemoryExtractionJobPayload(
            conversationID: conversationID,
            messageIDs: relevant.suffix(6).map(\.id),
            extractorVersion: MemoryExtraction.version)
        guard let data = try? JSONEncoder().encode(payload),
            let json = String(data: data, encoding: .utf8)
        else { return }
        let job = MemoryJob(
            conversationID: conversationID, kind: .extraction, payload: json)
        Task { [weak self] in
            guard let self, let store = self.store else { return }
            _ = try? await store.enqueue(job)
            self.drainJobs()
        }
    }

    /// Explicit "Запомни…" command. Sensitive text needs confirmation first.
    @discardableResult
    func rememberExplicit(
        _ text: String,
        conversationID: UUID?,
        messageID: UUID?,
        confirmed: Bool = false
    ) async -> Bool {
        guard isEnabled, store != nil else { return false }
        guard let sanitized = MemoryPrivacyFilter.sanitize(text) else { return false }
        if !confirmed, MemoryPrivacyFilter.isSensitive(sanitized) {
            pendingConfirmation = PendingConfirmation(
                text: sanitized,
                conversationID: conversationID,
                messageID: messageID,
                reason: MemoryPrivacyFilter.reason(for: sanitized) ?? "sensitive")
            return false
        }
        let candidate = MemoryExtractionCandidate(
            kind: .semantic,
            subject: "пользователь",
            predicate: "сообщил",
            object: sanitized,
            importance: 0.9,
            confidence: 1,
            quote: sanitized,
            text: sanitized)
        await save(
            [candidate],
            conversationID: conversationID,
            explicitMessageID: messageID,
            allowSensitive: confirmed,
            indexAfter: false)
        Task { [weak self] in
            await self?.finishIndexing()
        }
        return true
    }

    func confirmPendingMemory() async {
        guard let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        _ = await rememberExplicit(
            pending.text,
            conversationID: pending.conversationID,
            messageID: pending.messageID,
            confirmed: true)
    }

    func cancelPendingMemory() {
        pendingConfirmation = nil
    }

    func forgetCandidates(for query: String) async -> [MemoryItem] {
        guard let store else { return [] }
        return (try? await store.memories(search: query, limit: 50)) ?? []
    }

    /// Looks up matches and parks them for an explicit destructive confirmation.
    @discardableResult
    func requestForget(query: String) async -> [MemoryItem] {
        let hits = await forgetCandidates(for: query)
        pendingForget = hits
        return hits
    }

    func confirmForget() async {
        let ids = pendingForget.map(\.id)
        pendingForget = []
        await forget(ids: ids)
    }

    func cancelForget() {
        pendingForget = []
    }

    func requestClearAll() {
        pendingClearAll = true
    }

    func cancelClearAll() {
        pendingClearAll = false
    }

    func confirmClearAll() async {
        pendingClearAll = false
        await clearAll()
    }

    func forget(ids: [UUID]) async {
        guard let store else { return }
        for id in ids {
            _ = try? await store.delete(id: id)
        }
        await refreshStats()
    }

    func profileMemories() async -> [MemoryItem] {
        guard let store else { return [] }
        let all = (try? await store.memories(status: .active, limit: 500)) ?? []
        return all.filter { $0.tags.contains("profile") || $0.subject == "пользователь" }
    }

    func clearAll() async {
        guard let store else { return }
        jobTask?.cancel()
        await jobTask?.value
        jobTask = nil
        prepareTask?.cancel()
        prepareTask = nil
        do {
            try await store.deleteAll()
            cache.removeAll()
            await embedding.unload()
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
        guard isEnabled, let store else { return }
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

    // MARK: - Jobs

    func resumePendingJobs() {
        guard store != nil else { return }
        Task { [weak self] in
            guard let self, let store = self.store else { return }
            _ = try? await store.resetRunningJobs()
            self.drainJobs()
        }
    }

    private func drainJobs() {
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
            guard let job = try? await store.nextJob() else { break }
            do {
                switch job.kind {
                case .extraction:
                    try await runExtraction(job, store: store)
                case .embeddingBuild:
                    await indexIfNeeded(store: store)
                }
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

    private func runExtraction(_ job: MemoryJob, store: MemoryStore) async throws {
        guard settings.isEnabled, settings.autoExtraction,
            let data = job.payload.data(using: .utf8),
            let payload = try? JSONDecoder().decode(
                MemoryExtractionJobPayload.self, from: data)
        else { return }
        let stored = historyStore.load().first { $0.id == payload.conversationID }
        guard let stored, settings.isEnabled(for: stored) else { return }
        try Task.checkCancellation()
        var byID: [UUID: StoredChatMessage] = [:]
        for message in stored.messages {
            if let id = message.id { byID[id] = message }
        }
        var selected = payload.messageIDs.compactMap { byID[$0] }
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
        let candidates = try await MemoryExtractor(engine: engine).extract(from: restored)
        await save(
            candidates,
            conversationID: payload.conversationID,
            explicitMessageID: nil,
            messageIDsByQuote: messageIDsByQuote)
    }

    // MARK: - Saving candidates

    private func save(
        _ candidates: [MemoryExtractionCandidate],
        conversationID: UUID?,
        explicitMessageID: UUID?,
        allowSensitive: Bool = false,
        messageIDsByQuote: [String: UUID] = [:],
        indexAfter: Bool = true
    ) async {
        guard !Task.isCancelled, let store, !candidates.isEmpty else { return }
        let accepted = candidates.filter { candidate in
            allowSensitive || !MemoryPrivacyFilter.isSensitive(candidate.text)
        }
        guard !accepted.isEmpty else { return }

        let primarySpace = try? await store.activeSpace(
            for: .embeddingGemma,
            modelID: settings.embeddingModelID,
            dim: settings.embeddingDimensions)
        if primarySpace != nil, embeddingState != .ready {
            await loadEmbedderIfPossible()
        }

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
                messageID: explicitMessageID
                    ?? messageIDsByQuote[candidate.quote]
                    ?? messageIDsByQuote[MemoryTextNormalizer.normalize(candidate.quote)],
                quote: candidate.quote)

            switch decision {
            case .insert, .insertNeedsReview:
                if case .insertNeedsReview = decision { item.needsReview = true }
                _ = try? await store.insert(item, sources: [source])
                if let primarySpace, let vector {
                    _ = try? await store.storeEmbedding(
                        memoryID: item.id, space: primarySpace, vector: vector)
                    existingVectors[item.id] = vector
                }
            case .merge(let existingID):
                guard var existing = try? await store.memory(id: existingID) else { continue }
                existing.text = MemoryConsolidator.mergedText(existing, item)
                existing.normalizedText = MemoryTextNormalizer.normalize(existing.text)
                existing.tags = MemoryConsolidator.mergedTags(existing, item)
                existing.importance = max(existing.importance, item.importance)
                existing.confidence = max(existing.confidence, item.confidence)
                existing.updatedAt = Date()
                _ = try? await store.update(existing)
                var mergedSource = source
                mergedSource.memoryID = existingID
                _ = try? await store.addSource(mergedSource)
                if let primarySpace, let vector {
                    _ = try? await store.storeEmbedding(
                        memoryID: existingID, space: primarySpace, vector: vector)
                    existingVectors[existingID] = vector
                }
            case .supersede(let existingID):
                _ = try? await store.setStatus(
                    .superseded, id: existingID, supersededBy: item.id)
                _ = try? await store.insert(item, sources: [source])
                if let primarySpace, let vector {
                    _ = try? await store.storeEmbedding(
                        memoryID: item.id, space: primarySpace, vector: vector)
                    existingVectors[item.id] = vector
                }
            }
        }

        if indexAfter {
            await indexIfNeeded(store: store)
            await indexNaturalLanguage(store: store)
        }
        await enforceLimit(store: store)
        await refreshStats()
    }

    /// Indexes memories written by the immediate «Запомни» path after the UI
    /// has already received its confirmation.
    private func finishIndexing() async {
        guard let store else { return }
        await indexIfNeeded(store: store)
        await indexNaturalLanguage(store: store)
        await refreshStats()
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

    // MARK: - Indexes

    private func indexIfNeeded(store: MemoryStore) async {
        guard settings.semanticRetrieval,
            MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
        else { return }
        if embeddingState != .ready {
            await loadEmbedderIfPossible()
        }
        guard embeddingState == .ready else { return }

        do {
            if let active = try await store.activeSpace(
                for: .embeddingGemma,
                modelID: settings.embeddingModelID,
                dim: settings.embeddingDimensions)
            {
                let missing = try await store.missingActiveMemoryIDs(space: active)
                guard !missing.isEmpty else { return }
                try await embed(memoryIDs: missing, into: active, store: store)
            } else {
                let space = try await store.beginSpace(
                    provider: .embeddingGemma,
                    modelID: settings.embeddingModelID,
                    dim: settings.embeddingDimensions)
                let memories = try await store.activeMemories(limit: 5_000)
                try await embed(
                    memoryIDs: memories.map(\.id), into: space, store: store)
                try await store.activateSpace(space)
            }
        } catch {
            log(error)
        }
    }

    /// Explicit reindex request from the memory screen. Fills whatever is
    /// missing in the current space; a changed model/dimension starts a new
    /// building space and switches only after it is complete.
    func rebuildEmbeddingIndex() async {
        guard let store else { return }
        isWorking = true
        defer { isWorking = false }
        await indexIfNeeded(store: store)
        await refreshStats()
    }

    private func embed(
        memoryIDs: [UUID], into space: MemoryEmbeddingSpace, store: MemoryStore
    ) async throws {
        guard !memoryIDs.isEmpty else { return }
        var byID: [UUID: MemoryItem] = [:]
        for id in memoryIDs {
            if let item = try await store.memory(id: id) { byID[id] = item }
        }
        let ordered = memoryIDs.compactMap { byID[$0] }
        for start in stride(from: 0, to: ordered.count, by: MemoryEmbeddingRecipe.maxBatchSize) {
            let end = min(start + MemoryEmbeddingRecipe.maxBatchSize, ordered.count)
            let batch = Array(ordered[start..<end])
            let vectors = try await embedding.embed(
                batch.map(\.text), as: .document, dimension: space.dim)
            for (item, vector) in zip(batch, vectors) {
                try await store.storeEmbedding(
                    memoryID: item.id, space: space, vector: vector)
            }
        }
    }

    private func indexNaturalLanguage(store: MemoryStore) async {
        guard settings.naturalLanguageFallback else { return }
        let memories = (try? await store.activeMemories(limit: 5_000)) ?? []
        var groups: [String: (embedder: NaturalLanguageEmbedder, items: [MemoryItem])] = [:]
        for memory in memories {
            guard let embedder = NaturalLanguageEmbedder.make(for: memory.text) else {
                continue
            }
            var group = groups[embedder.modelID] ?? (embedder, [])
            group.items.append(memory)
            groups[embedder.modelID] = group
        }

        for (_, group) in groups {
            let space: MemoryEmbeddingSpace
            if let active = try? await store.activeSpace(
                for: .naturalLanguage,
                modelID: group.embedder.modelID,
                dim: group.embedder.dimension)
            {
                space = active
            } else if let building = try? await store.beginSpace(
                provider: .naturalLanguage,
                modelID: group.embedder.modelID,
                dim: group.embedder.dimension)
            {
                space = building
            } else {
                continue
            }

            let missing = (try? await store.missingActiveMemoryIDs(space: space)) ?? []
            let relevant = group.items.filter { missing.contains($0.id) }
            for item in relevant {
                guard let vector = group.embedder.embed(item.text) else { continue }
                _ = try? await store.storeEmbedding(
                    memoryID: item.id, space: space, vector: vector)
            }
            _ = try? await store.activateSpace(space, requireComplete: false)
        }
    }

    private func enforceLimit(store: MemoryStore) async {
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
        pinned: Bool? = nil
    ) async -> [MemoryItem] {
        guard let store else { return [] }
        return (try? await store.memories(
            search: search, kind: kind, status: status,
            needsReview: needsReview, pinned: pinned)) ?? []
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
        // normal indexers rebuild only this missing memory.
        _ = try? await store.deleteEmbeddings(memoryID: updated.id)
        _ = try? await store.update(updated)
        await indexIfNeeded(store: store)
        await indexNaturalLanguage(store: store)
        await refreshStats()
    }

    func delete(id: UUID) async {
        guard let store else { return }
        _ = try? await store.delete(id: id)
        await refreshStats()
    }

    func setPinned(_ pinned: Bool, id: UUID) async {
        guard let store else { return }
        _ = try? await store.setPinned(pinned, id: id)
        await refreshStats()
    }

    func markReviewed(_ id: UUID) async {
        guard let store else { return }
        _ = try? await store.setNeedsReview(false, id: id)
        await refreshStats()
    }

    func removeConversationSources(conversationID: UUID) async -> Int {
        guard let store else { return 0 }
        let deleted = (try? await store.removeSources(conversationID: conversationID)) ?? 0
        await refreshStats()
        return deleted
    }

    // MARK: - Helpers

    private func withTimeout(
        _ operation: @escaping @MainActor () async -> String?
    ) async -> String? {
        enum Outcome: Sendable {
            case value(String?)
            case timeout
        }
        return await withTaskGroup(of: Outcome.self) { group in
            group.addTask { .value(await operation()) }
            group.addTask { [timeout = retrievalTimeout] in
                try? await Task.sleep(for: timeout)
                return .timeout
            }
            let first = await group.next() ?? .timeout
            group.cancelAll()
            switch first {
            case .value(let value): return value
            case .timeout: return nil
            }
        }
    }

    private func log(_ error: Error) {
        #if DEBUG
            print("MEMORY: \(error)")
        #endif
    }
}
