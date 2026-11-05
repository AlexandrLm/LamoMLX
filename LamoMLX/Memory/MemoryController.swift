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

    struct PendingToolProposal: Identifiable, Equatable, Sendable {
        let id = UUID()
        var text: String
        var conversationID: UUID?
        var messageID: UUID?
        var isSensitive: Bool
    }

    var settings: MemorySettings {
        didSet { settings.save() }
    }
    var stats = MemoryStats()
    var embeddingState: EmbeddingState = .unavailable
    var embeddingDownloadProgress: Double?
    var pendingConfirmation: PendingConfirmation?
    var pendingToolProposal: PendingToolProposal?
    var pendingForget: [MemoryItem] = []
    var pendingClearAll = false
    var lastError: String?
    var isWorking = false

    @ObservationIgnored private let engine: any InferenceEngineProtocol
    @ObservationIgnored private let historyStore: ChatHistoryStore
    @ObservationIgnored private let store: MemoryStore?
    @ObservationIgnored private let embedding: MemoryEmbeddingService
    @ObservationIgnored private let cache = MemoryEmbeddingCache()
    @ObservationIgnored private var jobTask: Task<Void, Never>?
    @ObservationIgnored private var idleUnloadTask: Task<Void, Never>?
    @ObservationIgnored private var backfillInFlight = false
    /// Fire-and-forget indexing. `clearAll` cancels and awaits these before
    /// wiping, so a queued write cannot land after the deletion.
    @ObservationIgnored private var backgroundTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var statsRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var isClearing = false
    /// Serializes consolidation so two saves cannot both miss an existing
    /// memory and insert the same fact twice.
    @ObservationIgnored private var isSaving = false
    @ObservationIgnored private var saveWaiters: [CheckedContinuation<Void, Never>] = []
    /// Bumped by destructive operations. Work that started earlier checks the
    /// value before writing and drops its result instead of resurrecting rows.
    @ObservationIgnored private var generation = 0
    #if os(macOS)
        @ObservationIgnored private var memoryPressureSource: DispatchSourceMemoryPressure?
    #endif

    private let retrievalTimeout: Duration = .milliseconds(300)
    private let idleUnloadDelay: Duration = .seconds(75)

    init(
        engine: any InferenceEngineProtocol,
        historyStore: ChatHistoryStore,
        settings: MemorySettings = .load(),
        embedding: MemoryEmbeddingService = .shared
    ) {
        self.engine = engine
        self.historyStore = historyStore
        self.settings = settings.sanitized()
        self.embedding = embedding
        self.store = try? MemoryStore(directory: historyStore.directory)

        if store == nil {
            embeddingState = .unavailable
            lastError = String(localized: "Не удалось открыть базу памяти.")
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
        if !settings.isEnabled {
            pendingToolProposal = nil
            generation &+= 1
            cache.removeAll()
            idleUnloadTask?.cancel()
            idleUnloadTask = nil
            Task { await embedding.unload() }
            Task { [weak self] in await self?.stopBackgroundWork() }
        }
        if settings.isEnabled,
            !previous.isEnabled
                || previous.embeddingModelID != settings.embeddingModelID
                || previous.embeddingDimensions != settings.embeddingDimensions
        {
            scheduleEmbeddingBuild()
        }
        if settings.isEnabled, settings.indexHistory,
            !previous.isEnabled || !previous.indexHistory
        {
            Task { [weak self] in
                await self?.backfillHistory()
            }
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
        runBackground { [weak self] in
            guard let self, !Task.isCancelled else { return }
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
        // The embedding model is intentionally not loaded on app/model start:
        // it can add ~600–700 MB beside LFM3. It loads on first semantic
        // retrieval or an explicit reindex instead.
        Task { [weak self] in
            await self?.backfillHistory()
            await self?.consolidateIfNeeded()
        }
    }

    func handleSceneActive() {
        resumePendingJobs()
    }

    /// Embedding weights are auxiliary: release them when the app leaves the
    /// foreground, but keep the chat model and its KV cache intact.
    func handleAppBackground() {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        Task { await embedding.unload() }
        cache.removeAll()
        embeddingState =
            MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
            ? .downloaded : .notDownloaded
    }

    func handleMemoryPressure() {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        Task { await embedding.handleMemoryPressure() }
        cache.removeAll()
        embeddingState =
            MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
            ? .downloaded : .notDownloaded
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
                let activeCount = try await store.activeCount()
                let chunkCount =
                    self.settings.historyRetrieval ? try await store.chunkCount() : 0
                guard activeCount > 0 || chunkCount > 0 else { return nil }

                let totalBudget = min(
                    self.settings.retrievalTokenBudget,
                    max(120, contextTokenLimit / 10))
                let historyBudget: Int
                if self.settings.historyRetrieval, chunkCount > 0 {
                    historyBudget =
                        activeCount > 0
                        ? min(totalBudget, min(320, max(200, totalBudget * 3 / 5)))
                        : totalBudget
                } else {
                    historyBudget = 0
                }
                let memoryBudget = max(0, totalBudget - historyBudget)

                let rankedMemories =
                    activeCount > 0
                    ? try await self.retrieve(
                        query: query, store: store, budget: memoryBudget) : []
                let rankedChunks: [RankedChunk]
                if historyBudget > 0, chunkCount > 0 {
                    rankedChunks = try await self.retrieveChunks(
                        query: query,
                        store: store,
                        conversationID: conversationID)
                } else {
                    rankedChunks = []
                }
                guard !rankedMemories.isEmpty || !rankedChunks.isEmpty else { return nil }

                let ids = rankedMemories.prefix(6).map(\.memory.id)
                if !ids.isEmpty {
                    _ = try? await store.markAccessed(Array(ids))
                }
                let memoryBlock = MemoryContextBuilder.build(
                    rankedMemories, budgetTokens: memoryBudget)
                let historyBlock = ConversationContextBuilder.build(
                    rankedChunks, budgetTokens: historyBudget)
                let blocks = [historyBlock, memoryBlock].compactMap { $0 }
                return blocks.isEmpty ? nil : blocks.joined(separator: "\n\n")
            } catch {
                self.log(error)
                return nil
            }
        }

        return await withTimeout(operation)
    }

    /// Explicit `query_own_history` lookup. Always keyword-only: the tool must
    /// work without loading the embedding model, and only chats that still
    /// have memory enabled can be cited.
    func searchHistory(
        query: String,
        excluding conversationID: UUID?,
        limit: Int = 4
    ) async -> [ConversationHistorySnippet] {
        guard isEnabled, settings.indexHistory, let store else { return [] }
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2 else { return [] }

        do {
            let hits = try await store.searchChunksFTS(cleaned, limit: 200)
            guard !hits.isEmpty else { return [] }
            let conversations = historyStore.load().filter {
                $0.id != conversationID && settings.isEnabled(for: $0)
            }
            guard !conversations.isEmpty else { return [] }
            return ConversationHistorySearchBuilder.snippets(
                query: cleaned,
                hits: hits,
                conversations: conversations,
                excluding: conversationID,
                limit: limit)
        } catch {
            log(error)
            return []
        }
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
            if embeddingState == .downloaded {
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

    private func retrieveChunks(
        query: String,
        store: MemoryStore,
        conversationID: UUID?
    ) async throws -> [RankedChunk] {
        guard settings.historyRetrieval else { return [] }
        let chunks = try await store.chunks(excluding: conversationID, limit: 5_000)
        guard !chunks.isEmpty else { return [] }
        let ftsHits = try await store.searchChunksFTS(query, limit: 200)
        let keywordScores = Dictionary(
            uniqueKeysWithValues: ftsHits.map { ($0.chunk.id, $0.rawBM25) })
        let recentFallback =
            MemoryQueryAnalyzer.isMemoryQuestion(query)
            ? chunks.prefix(3).map {
                RankedChunk(chunk: $0, score: 0.5, semantic: 0)
            } : []

        func finish(_ ranked: [RankedChunk]) -> [RankedChunk] {
            ranked.isEmpty ? recentFallback : ranked
        }

        if settings.semanticRetrieval,
            let space = try await store.activeSpace(
                for: .embeddingGemma,
                modelID: settings.embeddingModelID,
                dim: settings.embeddingDimensions)
        {
            if embeddingState == .downloaded {
                await loadEmbedderIfPossible()
            }
            if embeddingState == .ready {
                do {
                    let vector = try await cachedQueryVector(
                        query, space: space, kind: .embeddingGemma)
                    let vectors = try await store.activeChunkEmbeddings(space: space)
                    touchEmbedding()
                    return finish(
                        ConversationRanker().rank(
                            query: query,
                            chunks: chunks,
                            vectors: vectors,
                            queryVector: vector,
                            keywordScores: keywordScores,
                            mode: .embeddingGemma))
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
            let vectors = try await store.activeChunkEmbeddings(space: space)
            return finish(
                ConversationRanker().rank(
                    query: query,
                    chunks: chunks,
                    vectors: vectors,
                    queryVector: queryVector,
                    keywordScores: keywordScores,
                    mode: .naturalLanguage))
        }

        return finish(
            ConversationRanker().rank(
                query: query,
                chunks: chunks,
                vectors: [:],
                queryVector: nil,
                keywordScores: keywordScores,
                mode: .keywordOnly))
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
        runBackground { [weak self] in
            guard let self, let store = self.store, !Task.isCancelled else { return }
            _ = try? await store.enqueue(job)
            self.drainJobs()
        }
    }

    // MARK: - Conversation index

    /// Indexes the last successful exchange without an LLM. This is what makes
    /// a one-message chat recallable; fact extraction is a separate channel.
    func indexTurn(conversationID: UUID, messages: [ChatMessage]) {
        guard isEnabled, settings.indexHistory else { return }
        let chunk = ConversationChunkBuilder.liveChunk(
            conversationID: conversationID, messages: messages)
        guard let chunk else { return }
        runBackground { [weak self] in
            guard let self, let store = self.store, !Task.isCancelled else { return }
            let inserted = (try? await store.insertChunk(chunk)) ?? false
            // A replayed turn keeps the row from the first call, so searching
            // for the replayed id would only find a chunk that does not exist.
            if inserted {
                await self.indexChunksIfNeeded(
                    store: store,
                    chunkIDs: [chunk.id],
                    allowPrimaryLoad: false)
            }
            self.scheduleStatsRefresh()
        }
    }

    /// Turning memory off for a chat removes its derived dialogue index. Facts
    /// are separate and are not deleted by this call.
    func removeConversationChunks(conversationID: UUID) async {
        guard let store else { return }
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

    /// Builds the raw-dialogue index for every conversation that has memory
    /// enabled. No LLM calls; message chunks are deterministic.
    @discardableResult
    func backfillHistory(force: Bool = false) async -> Int {
        guard isEnabled, settings.indexHistory, let store,
            !backfillInFlight
        else { return 0 }
        backfillInFlight = true
        defer { backfillInFlight = false }
        let previousWorking = isWorking
        if force { isWorking = true }
        defer {
            if force { isWorking = previousWorking }
        }

        let conversations = historyStore.load()
        let generation = self.generation
        var inserted: [UUID] = []
        for conversation in conversations {
            guard generation == self.generation, !Task.isCancelled else { break }
            guard settings.isEnabled(for: conversation) else { continue }
            let start =
                force
                ? 0
                : ((try? await store.indexState(conversationID: conversation.id)) ?? 0)
            guard conversation.messages.count > start else { continue }
            let result = ConversationChunkBuilder.storedChunks(
                for: conversation, startingAt: start, limit: 5_000)
            do {
                guard generation == self.generation else { break }
                let ids = try await store.insertChunks(result.chunks)
                inserted.append(contentsOf: ids)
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
            await indexChunksIfNeeded(
                store: store, chunkIDs: inserted, allowPrimaryLoad: force)
        }
        await refreshStats()
        return inserted.count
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

    /// A model-initiated memory change is only a proposal. The user confirms
    /// it in the memory dialog before anything is saved or deleted.
    func proposeToolMemory(
        _ request: MemoryWriteRequest,
        conversationID: UUID?,
        messageID: UUID?
    ) async -> MemoryWriteOutcome {
        guard isEnabled, store != nil else { return .unavailable }

        switch request {
        case .remember(let text):
            guard pendingToolProposal == nil else {
                return .rejected(
                    "A memory proposal is already pending. Wait for the user's decision.")
            }
            guard let sanitized = MemoryPrivacyFilter.sanitize(text),
                !sanitized.isEmpty
            else {
                return .rejected("This text is not suitable for memory.")
            }
            pendingToolProposal = PendingToolProposal(
                text: sanitized,
                conversationID: conversationID,
                messageID: messageID,
                isSensitive: MemoryPrivacyFilter.isSensitive(sanitized))
            return .proposalPending

        case .forget(let query):
            let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleaned.count >= 2 else {
                return .rejected("Clarify exactly what to forget.")
            }
            let hits = await requestForget(query: cleaned)
            return hits.isEmpty ? .notFound : .forgetPending(count: hits.count)
        }
    }

    func confirmToolProposal() async {
        guard let proposal = pendingToolProposal else { return }
        pendingToolProposal = nil
        _ = await rememberExplicit(
            proposal.text,
            conversationID: proposal.conversationID,
            messageID: proposal.messageID,
            confirmed: true)
    }

    func cancelToolProposal() {
        pendingToolProposal = nil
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
        return all.filter {
            $0.tags.contains("profile") || $0.subject == "пользователь"
                || $0.subject == "user"
        }
    }

    func clearAll() async {
        guard let store else { return }
        pendingToolProposal = nil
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
            let generation = self.generation
            guard let job = try? await store.nextJob() else { break }
            guard generation == self.generation else { return }
            do {
                switch job.kind {
                case .extraction:
                    try await runExtraction(
                        job, store: store, expectedGeneration: generation)
                case .embeddingBuild:
                    await indexIfNeeded(store: store)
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
            messageIDsByQuote: messageIDsByQuote,
            expectedGeneration: expectedGeneration)
    }

    // MARK: - Saving candidates

    private func save(
        _ candidates: [MemoryExtractionCandidate],
        conversationID: UUID?,
        explicitMessageID: UUID?,
        allowSensitive: Bool = false,
        messageIDsByQuote: [String: UUID] = [:],
        indexAfter: Bool = true,
        expectedGeneration: Int? = nil
    ) async {
        guard !Task.isCancelled, let store, !candidates.isEmpty else { return }
        let generation = expectedGeneration ?? self.generation
        guard isCurrent(generation) else { return }
        await acquireSaveLock()
        defer { releaseSaveLock() }
        guard isCurrent(generation) else { return }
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

            guard isCurrent(generation) else { return }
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
                guard isCurrent(generation) else { return }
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
                guard isCurrent(generation) else { return }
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

        guard isCurrent(generation) else { return }
        if indexAfter {
            await indexIfNeeded(store: store)
            await indexNaturalLanguage(store: store)
            await indexChunksIfNeeded(store: store)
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
        await indexChunksIfNeeded(store: store)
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

    private func indexIfNeeded(
        store: MemoryStore, allowLoad: Bool = false
    ) async {
        guard !Task.isCancelled else { return }
        guard settings.semanticRetrieval,
            MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
        else { return }
        if embeddingState != .ready {
            guard allowLoad else { return }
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
        await indexIfNeeded(store: store, allowLoad: true)
        await indexChunksIfNeeded(store: store)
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
            try Task.checkCancellation()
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

    private func indexChunksIfNeeded(
        store: MemoryStore,
        chunkIDs: [UUID]? = nil,
        allowPrimaryLoad: Bool = false
    ) async {
        guard !Task.isCancelled else { return }
        var primaryWorked = false
        if settings.semanticRetrieval,
            MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID),
            allowPrimaryLoad || embeddingState == .ready
        {
            if embeddingState != .ready {
                await loadEmbedderIfPossible()
            }
            if embeddingState == .ready {
                do {
                    var space = try await store.activeSpace(
                        for: .embeddingGemma,
                        modelID: settings.embeddingModelID,
                        dim: settings.embeddingDimensions)
                    if space == nil {
                        await indexIfNeeded(
                            store: store, allowLoad: allowPrimaryLoad)
                        space = try await store.activeSpace(
                            for: .embeddingGemma,
                            modelID: settings.embeddingModelID,
                            dim: settings.embeddingDimensions)
                    }
                    if let space {
                        let ids: [UUID]
                        if let chunkIDs {
                            ids = chunkIDs
                        } else {
                            ids = try await store.missingChunkIDs(space: space)
                        }
                        if !ids.isEmpty {
                            try await embedChunks(ids: ids, into: space, store: store)
                        }
                        primaryWorked = true
                    }
                } catch {
                    log(error)
                }
            }
        }
        if !primaryWorked, let chunkIDs {
            await indexChunkNaturalLanguage(store: store, chunkIDs: chunkIDs)
        }
    }

    private func embedChunks(
        ids: [UUID], into space: MemoryEmbeddingSpace, store: MemoryStore
    ) async throws {
        let chunks = try await store.chunks(ids: ids)
        guard !chunks.isEmpty else { return }
        for start in stride(
            from: 0, to: chunks.count, by: MemoryEmbeddingRecipe.maxBatchSize)
        {
            try Task.checkCancellation()
            let end = min(start + MemoryEmbeddingRecipe.maxBatchSize, chunks.count)
            let batch = Array(chunks[start..<end])
            let vectors = try await embedding.embed(
                batch.map(\.text), as: .document, dimension: space.dim)
            for (chunk, vector) in zip(batch, vectors) {
                try await store.storeChunkEmbedding(
                    chunkID: chunk.id, space: space, vector: vector)
            }
        }
    }

    private func indexChunkNaturalLanguage(
        store: MemoryStore, chunkIDs: [UUID]? = nil
    ) async {
        guard settings.naturalLanguageFallback else { return }
        let chunks: [ConversationChunk]
        if let chunkIDs {
            chunks = (try? await store.chunks(ids: chunkIDs)) ?? []
        } else {
            chunks = (try? await store.chunks(limit: 5_000)) ?? []
        }
        var groups: [String: (embedder: NaturalLanguageEmbedder, items: [ConversationChunk])] = [:]
        for chunk in chunks {
            guard let embedder = NaturalLanguageEmbedder.make(for: chunk.text) else {
                continue
            }
            var group = groups[embedder.modelID] ?? (embedder, [])
            group.items.append(chunk)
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
            for chunk in group.items {
                guard let vector = group.embedder.embed(chunk.text) else { continue }
                _ = try? await store.storeChunkEmbedding(
                    chunkID: chunk.id, space: space, vector: vector)
            }
            _ = try? await store.activateSpace(space, requireComplete: false)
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

    func removeConversationSources(conversationID: UUID) async -> Int {
        guard let store else { return 0 }
        let deleted = (try? await store.removeSources(conversationID: conversationID)) ?? 0
        await refreshStats()
        return deleted
    }

    // MARK: - Helpers

    /// Runs fire-and-forget indexing that `clearAll` can stop. Untracked tasks
    /// used to outlive a wipe and write deleted rows back into the database.
    private func runBackground(_ operation: @escaping @MainActor () async -> Void) {
        guard !isClearing else { return }
        let id = UUID()
        backgroundTasks[id] = Task { @MainActor [weak self] in
            await operation()
            self?.backgroundTasks[id] = nil
        }
    }

    private func stopBackgroundWork() async {
        let tasks = Array(backgroundTasks.values)
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
        backgroundTasks.removeAll()
        statsRefreshTask?.cancel()
        statsRefreshTask = nil
        jobTask?.cancel()
        jobTask = nil
    }

    /// Coalesces refresh bursts: one turn used to run nine COUNT queries, so a
    /// fast conversation serialized dozens of identical stats reads.
    private func scheduleStatsRefresh() {
        statsRefreshTask?.cancel()
        statsRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, let self else { return }
            await self.refreshStats()
        }
    }

    private func isCurrent(_ expected: Int) -> Bool {
        expected == generation && !isClearing && !Task.isCancelled
    }

    /// Cooperative lock over consolidation. Two explicit «Запомни» calls that
    /// both read the same absence before either inserted used to create twins.
    private func acquireSaveLock() async {
        while isSaving {
            await withCheckedContinuation { saveWaiters.append($0) }
        }
        isSaving = true
    }

    private func releaseSaveLock() {
        isSaving = false
        let waiters = saveWaiters
        saveWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    /// Races retrieval against a hard deadline. A task group would wait for the
    /// loser to finish even after the timeout fired, so the two racers are
    /// independent tasks and a gate resumes the continuation exactly once.
    private func withTimeout(
        _ operation: @escaping @MainActor () async -> String?
    ) async -> String? {
        let gate = TimeoutGate()
        return await withCheckedContinuation {
            (continuation: CheckedContinuation<String?, Never>) in
            let operationTask = Task { @MainActor in
                let value = await operation()
                _ = gate.resolve(value, continuation)
            }
            Task { @MainActor [timeout = retrievalTimeout] in
                try? await Task.sleep(for: timeout)
                guard gate.resolve(nil, continuation) else { return }
                // The deadline won: stop the abandoned retrieval instead of
                // letting it keep scanning or embedding in the background.
                operationTask.cancel()
            }
        }
    }

    private func log(_ error: Error) {
        #if DEBUG
            print("MEMORY: \(error)")
        #endif
    }
}

/// Resumes one continuation from whichever task wins the timeout race.
@MainActor
private final class TimeoutGate {
    private var isResolved = false

    func resolve(
        _ value: String?,
        _ continuation: CheckedContinuation<String?, Never>
    ) -> Bool {
        guard !isResolved else { return false }
        isResolved = true
        continuation.resume(returning: value)
        return true
    }
}
