import Foundation
import HuggingFace
import Observation

/// One hit returned by the passive memory store. The memory tool wraps these
/// results as external data before they reach the model.
nonisolated struct MemorySearchResult: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case fact
        case conversation
    }

    let id: UUID
    let kind: Kind
    let text: String
    let createdAt: Date
    let conversationID: UUID?
    let score: Double
}

/// Public facade used by `ChatModel` and the memory screens. Every database
/// or embedding failure degrades to a chat without memory; it never blocks the
/// answer. Memory is write-only for the prompt: turns and facts are stored and
/// embedded, and only an explicit `search` reads them back.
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

    var settings: MemorySettings {
        didSet { settings.save() }
    }
    var stats = MemoryStats()
    var embeddingState: EmbeddingState = .unavailable
    var embeddingDownloadProgress: Double?
    var lastError: String?
    var isWorking = false

    @ObservationIgnored private let engine: any InferenceEngineProtocol
    @ObservationIgnored private let historyStore: ChatHistoryStore
    @ObservationIgnored private let store: MemoryStore?
    @ObservationIgnored private let embedding: MemoryEmbeddingService
    @ObservationIgnored private let naturalLanguage: NaturalLanguageEmbedder
    @ObservationIgnored private let cache = MemoryEmbeddingCache()
    @ObservationIgnored private var jobTask: Task<Void, Never>?
    @ObservationIgnored private var idleUnloadTask: Task<Void, Never>?
    @ObservationIgnored private var backfillInFlight = false
    @ObservationIgnored private var naturalLanguageBackfillStarted = false
    /// Fire-and-forget indexing. `clearAll` cancels and awaits these before
    /// wiping, so a queued write cannot land after the deletion.
    @ObservationIgnored private var backgroundTasks: [UUID: Task<Void, Never>] = [:]
    /// Chats deleted during this session. In-flight indexing and extraction
    /// check this set before writing, so a late task cannot resurrect rows.
    @ObservationIgnored private var deletedConversations: Set<UUID> = []
    @ObservationIgnored private var activeExtractionConversationID: UUID?
    @ObservationIgnored private var statsRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var isClearing = false
    /// Bumped by destructive operations. Work that started earlier checks the
    /// value before writing and drops its result instead of resurrecting rows.
    @ObservationIgnored private var generation = 0
    #if os(macOS)
        @ObservationIgnored private var memoryPressureSource: DispatchSourceMemoryPressure?
    #endif

    private let idleUnloadDelay: Duration = .seconds(75)

    init(
        engine: any InferenceEngineProtocol,
        historyStore: ChatHistoryStore,
        settings: MemorySettings = .load(),
        embedding: MemoryEmbeddingService = .shared,
        naturalLanguage: NaturalLanguageEmbedder = .shared
    ) {
        self.engine = engine
        self.historyStore = historyStore
        self.settings = settings.sanitized()
        self.embedding = embedding
        self.naturalLanguage = naturalLanguage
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

    /// NaturalLanguage is a fallback for a missing checkpoint, never for an
    /// unloaded one. The file check is authoritative even if `embeddingState`
    /// is stale after an external deletion.
    private var isPrimaryEmbeddingAvailable: Bool {
        MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
    }

    func updateSettings(_ newValue: MemorySettings) {
        let previous = settings
        settings = newValue.sanitized()
        if previous.embeddingModelID != settings.embeddingModelID {
            cache.removeAll()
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
        runBackground { [weak self] in
            guard let self, !Task.isCancelled else { return }
            _ = try? await store.enqueue(job)
            self.drainJobs()
        }
    }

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
            let store, !NaturalLanguageEmbedder.availableModels().isEmpty
        else { return }
        naturalLanguageBackfillStarted = true
        runBackground { [weak self] in
            guard let self else { return }
            await self.indexNaturalLanguage(store: store)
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
        if let store {
            runBackground { [weak self] in
                guard let self else { return }
                await self.indexNaturalLanguage(store: store)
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

    // MARK: - Search

    /// Single read entry point for the future memory tool. Keyword matches work
    /// without the embedding model; when it is ready, cosine similarity is
    /// blended in. Nothing here is added to the prompt automatically.
    func search(
        query: String,
        limit: Int = 8,
        now: Date = Date()
    ) async -> [MemorySearchResult] {
        guard let store else { return [] }
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2, limit > 0 else { return [] }

        do {
            let factHits = try await store.searchFTS(cleaned, limit: 200, now: now)
            let chunkHits = try await store.searchChunksFTS(cleaned, limit: 200)
            // Built with a loop instead of `uniqueKeysWithValues`: a duplicated
            // FTS row must not crash the tool, it should just take the best
            // keyword score.
            var keywordFacts: [UUID: Double] = [:]
            for hit in factHits {
                keywordFacts[hit.memory.id] = min(
                    keywordFacts[hit.memory.id] ?? .greatestFiniteMagnitude,
                    hit.rawBM25)
            }
            var keywordChunks: [UUID: Double] = [:]
            for hit in chunkHits {
                keywordChunks[hit.chunk.id] = min(
                    keywordChunks[hit.chunk.id] ?? .greatestFiniteMagnitude,
                    hit.rawBM25)
            }

            // Start with FTS hits and union them with vector candidates. Replacing
            // keyword hits with the newest 5k chunks used to make an older excerpt
            // unfindable as soon as the embedding model was ready.
            var factsByID: [UUID: MemoryItem] = [:]
            for hit in factHits { factsByID[hit.memory.id] = hit.memory }
            var chunksByID: [UUID: ConversationChunk] = [:]
            for hit in chunkHits { chunksByID[hit.chunk.id] = hit.chunk }
            var factVectors: [UUID: [Float]] = [:]
            var chunkVectors: [UUID: [Float]] = [:]
            var queryVector: [Float]?

            // A tool call never downloads or loads the 600–700 MB checkpoint.
            // Gemma is used only when indexing already left it ready. NL is a
            // fallback for a missing checkpoint, not for an unloaded one.
            if let selection = await semanticSelection(
                for: cleaned, store: store)
            {
                queryVector = selection.queryVector
                factVectors = selection.factVectors
                chunkVectors = selection.chunkVectors
                for item in try await store.activeMemories(limit: 5_000, now: now) {
                    factsByID[item.id] = item
                }
                for chunk in try await store.chunks(limit: 5_000) {
                    chunksByID[chunk.id] = chunk
                }
            }

            // Ranking is pure work over up to every indexed vector. Keep it
            // off the main actor so a tool call cannot stall the transcript
            // while the answer is still streaming.
            let selected = await Self.rank(
                facts: factsByID,
                chunks: chunksByID,
                keywordFacts: keywordFacts,
                keywordChunks: keywordChunks,
                factVectors: factVectors,
                chunkVectors: chunkVectors,
                queryVector: queryVector,
                now: now,
                limit: limit)
            let accessed = selected.filter { $0.kind == .fact }.map(\.id)
            if !accessed.isEmpty {
                try? await store.markAccessed(accessed)
            }
            return selected
        } catch {
            log(error)
            return []
        }
    }

    /// Merges keyword and vector candidates into one ranked list.
    /// `nonisolated async` on purpose: the cosine loop walks every available
    /// vector and must run on the cooperative pool, not on the main actor.
    nonisolated private static func rank(
        facts: [UUID: MemoryItem],
        chunks: [UUID: ConversationChunk],
        keywordFacts: [UUID: Double],
        keywordChunks: [UUID: Double],
        factVectors: [UUID: [Float]],
        chunkVectors: [UUID: [Float]],
        queryVector: [Float]?,
        now: Date,
        limit: Int
    ) async -> [MemorySearchResult] {
        func score(id: UUID, rawKeyword: Double?, vectors: [UUID: [Float]]) -> Double {
            guard let queryVector, let vector = vectors[id],
                queryVector.count == vector.count
            else {
                return MemorySearchRanking.score(semantic: nil, keyword: rawKeyword)
            }
            return MemorySearchRanking.score(
                semantic: MemoryVectorCodec.cosine(queryVector, vector),
                keyword: rawKeyword)
        }

        var results: [MemorySearchResult] = []
        results.reserveCapacity(facts.count + chunks.count)
        for item in facts.values {
            let value = score(
                id: item.id,
                rawKeyword: keywordFacts[item.id],
                vectors: factVectors)
            let adjusted = MemorySearchRanking.adjust(
                value,
                importance: item.importance,
                ageDays: now.timeIntervalSince(item.updatedAt) / 86_400,
                halfLife: item.kind == .episodic ? 30 : 180)
            guard adjusted > 0 else { continue }
            results.append(
                MemorySearchResult(
                    id: item.id,
                    kind: .fact,
                    text: item.text,
                    createdAt: item.updatedAt,
                    conversationID: item.conversationID,
                    score: adjusted))
        }
        for chunk in chunks.values {
            let value = score(
                id: chunk.id,
                rawKeyword: keywordChunks[chunk.id],
                vectors: chunkVectors)
            let adjusted = MemorySearchRanking.adjust(
                value,
                ageDays: now.timeIntervalSince(chunk.createdAt) / 86_400,
                halfLife: 180)
            guard adjusted > 0 else { continue }
            results.append(
                MemorySearchResult(
                    id: chunk.id,
                    kind: .conversation,
                    text: chunk.text,
                    createdAt: chunk.createdAt,
                    conversationID: chunk.conversationID,
                    score: adjusted))
        }
        return MemorySearchRanking.diversify(results, limit: limit)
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

    private struct SemanticSelection: Sendable {
        var queryVector: [Float]
        var factVectors: [UUID: [Float]]
        var chunkVectors: [UUID: [Float]]
    }

    /// Prefers EmbeddingGemma, then the system NaturalLanguage models. Returns
    /// nil when neither channel has vectors, leaving FTS5 alone.
    private func semanticSelection(
        for query: String, store: MemoryStore
    ) async -> SemanticSelection? {
        guard !isPrimaryEmbeddingAvailable else {
            guard embeddingState == .ready,
                let space = try? await store.activeSpace(
                    for: .embeddingGemma,
                    modelID: settings.embeddingModelID,
                    dim: MemorySettings.embeddingDimension),
                let vector = try? await cachedQueryVector(
                    query, space: space, kind: .embeddingGemma)
            else { return nil }
            let facts = (try? await store.activeEmbeddings(space: space)) ?? [:]
            let chunks = (try? await store.activeChunkEmbeddings(space: space)) ?? [:]
            touchEmbedding()
            return SemanticSelection(
                queryVector: vector, factVectors: facts, chunkVectors: chunks)
        }
        return await naturalLanguageSelection(for: query, store: store)
    }

    private func naturalLanguageSelection(
        for query: String, store: MemoryStore
    ) async -> SemanticSelection? {
        guard !isPrimaryEmbeddingAvailable else { return nil }
        guard let language = NaturalLanguageEmbedder.language(for: query),
            let model = NaturalLanguageEmbedder.model(for: language),
            let space = try? await store.activeSpace(
                for: .naturalLanguage,
                modelID: model.id,
                dim: model.dimension,
                version: NaturalLanguageEmbedder.spaceVersion)
        else { return nil }

        let key = MemoryEmbeddingCache.key(
            provider: .naturalLanguage, modelID: space.modelID,
            dim: space.dim, version: space.version,
            kind: .query, text: query)
        let rawVector: [Float]
        if let cached = cache.value(for: key) {
            rawVector = cached
        } else {
            let embeddings = await naturalLanguage.embed([query])
            guard let embedding = embeddings.first ?? nil,
                embedding.model.id == space.modelID
            else { return nil }
            rawVector = embedding.vector
            cache.insert(rawVector, for: key)
        }

        let facts = (try? await store.activeEmbeddings(space: space)) ?? [:]
        let chunks = (try? await store.activeChunkEmbeddings(space: space)) ?? [:]
        return await Self.centeredSelection(
            rawVector: rawVector, facts: facts, chunks: chunks)
    }

    /// Mean-pooled contextual vectors are strongly anisotropic: unrelated
    /// sentences sit around 0.95 cosine. Subtracting the space centroid is what
    /// makes the shared relevance floor meaningful. `nonisolated async` keeps
    /// the loop over every vector off the main actor.
    nonisolated private static func centeredSelection(
        rawVector: [Float],
        facts: [UUID: [Float]],
        chunks: [UUID: [Float]]
    ) async -> SemanticSelection? {
        let all = Array(facts.values) + Array(chunks.values)
        guard all.count >= 8, let centroid = MemoryVectorCodec.centroid(all),
            let queryVector = MemoryVectorCodec.centered(rawVector, centroid: centroid)
        else { return nil }
        return SemanticSelection(
            queryVector: queryVector,
            factVectors: facts.compactMapValues {
                MemoryVectorCodec.centered($0, centroid: centroid)
            },
            chunkVectors: chunks.compactMapValues {
                MemoryVectorCodec.centered($0, centroid: centroid)
            })
    }

    private func touchEmbedding() {
        embeddingState = .ready
        scheduleIdleUnload()
    }

    // MARK: - Extraction

    /// Queues one fact-extraction pass after a successful answer. The job only
    /// inserts rows; it never feeds the transcript or the next prompt.
    func enqueueExtraction(conversationID: UUID, messages: [ChatMessage]) {
        guard store != nil else { return }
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
        guard !deletedConversations.contains(conversationID) else { return }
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
                await self.indexChunksIfNeeded(
                    store: store, allowPrimaryLoad: false)
                await self.indexNaturalLanguageChunks(store: store, ids: [chunk.id])
            }
            self.scheduleStatsRefresh()
        }
    }

    /// Deleting a chat removes its derived dialogue index. Facts are separate
    /// and are removed only with their own sources.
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
            await indexChunksIfNeeded(
                store: store, allowPrimaryLoad: force)
            await indexNaturalLanguageChunks(store: store, ids: inserted)
        }
        await refreshStats()
        return inserted.count
    }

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
                    await indexIfNeeded(store: store, allowLoad: true)
                    await indexChunksIfNeeded(
                        store: store, allowPrimaryLoad: true)
                    await indexNaturalLanguage(store: store)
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
        let restored = prepared.messages
        let messageIDsByQuote = prepared.messageIDsByQuote
        let candidates = try await MemoryExtractor(engine: engine).extract(from: restored)
        await save(
            candidates,
            conversationID: conversationID,
            messageIDsByQuote: messageIDsByQuote,
            expectedGeneration: expectedGeneration)
    }

    // MARK: - Saving candidates

    /// Stores every extracted fact and its embedding. There is no review or
    /// prompt path: duplicates are still consolidated so repeated facts do not
    /// fill the database.
    /// Reads the stored conversation off the main actor and keeps only what
    /// the extraction pass needs: the selected messages and the quote-to-id
    /// map used for provenance.
    nonisolated private static func extractionInput(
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

    private func save(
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
        guard !accepted.isEmpty else { return }
        var changedMemoryIDs: [UUID] = []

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
                changedMemoryIDs.append(item.id)
                if let primarySpace, let vector {
                    _ = try? await store.storeEmbedding(
                        memoryID: item.id, space: primarySpace, vector: vector)
                    existingVectors[item.id] = vector
                }
            }
        }

        guard isCurrent(generation) else { return }
        try? await store.refreshSpaceCounts()
        await indexIfNeeded(store: store, allowLoad: false)
        await indexNaturalLanguageMemories(store: store, ids: changedMemoryIDs)

        await enforceLimit(store: store)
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
        guard MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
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
                dim: MemorySettings.embeddingDimension)
            {
                let missing = try await store.missingActiveMemoryIDs(space: active)
                guard !missing.isEmpty else { return }
                try await embed(memoryIDs: missing, into: active, store: store)
            } else {
                let space = try await store.beginSpace(
                    provider: .embeddingGemma,
                    modelID: settings.embeddingModelID,
                    dim: MemorySettings.embeddingDimension)
                let memories = try await store.activeMemories(limit: 5_000)
                try await embed(
                    memoryIDs: memories.map(\.id), into: space, store: store)
                try await store.activateSpace(space)
            }
        } catch {
            log(error)
        }
    }

    /// Keeps the system-model index current. It runs only while the Gemma
    /// checkpoint is absent; with Gemma installed the NL index is neither
    /// built nor read.
    private func indexNaturalLanguage(
        store: MemoryStore,
        memoryIDs: [UUID]? = nil,
        chunkIDs: [UUID]? = nil
    ) async {
        await indexNaturalLanguageMemories(store: store, ids: memoryIDs)
        await indexNaturalLanguageChunks(store: store, ids: chunkIDs)
    }

    private func indexNaturalLanguageMemories(
        store: MemoryStore, ids: [UUID]? = nil
    ) async {
        guard !Task.isCancelled, !isPrimaryEmbeddingAvailable else { return }
        let models = NaturalLanguageEmbedder.availableModels()
        guard !models.isEmpty else { return }

        let items: [MemoryItem]
        if let ids {
            var fetched: [MemoryItem] = []
            for id in ids {
                if let item = try? await store.memory(id: id) { fetched.append(item) }
            }
            items = fetched.filter { $0.status == .active }
        } else {
            items = (try? await store.activeMemories(limit: 5_000)) ?? []
        }
        guard !items.isEmpty else { return }
        let grouped = Dictionary(grouping: items) {
            NaturalLanguageEmbedder.model(forText: $0.text)?.id
        }

        for model in models {
            guard !Task.isCancelled else { return }
            guard let candidates = grouped[model.id], !candidates.isEmpty else { continue }
            do {
                let space = try await store.beginSpace(
                    provider: .naturalLanguage,
                    modelID: model.id,
                    dim: model.dimension,
                    version: NaturalLanguageEmbedder.spaceVersion)
                let pending: [MemoryItem]
                if ids == nil {
                    let missing = Set(try await store.missingActiveMemoryIDs(space: space))
                    pending = candidates.filter { missing.contains($0.id) }
                } else {
                    pending = candidates
                }
                guard !pending.isEmpty else {
                    try await store.activateSpace(space, requireComplete: false)
                    continue
                }
                for start in stride(
                    from: 0, to: pending.count, by: MemoryEmbeddingRecipe.maxBatchSize)
                {
                    try Task.checkCancellation()
                    let end = min(
                        start + MemoryEmbeddingRecipe.maxBatchSize, pending.count)
                    let batch = Array(pending[start..<end])
                    let vectors = await naturalLanguage.embed(batch.map(\.text))
                    for (item, result) in zip(batch, vectors) {
                        guard let result, result.model.id == model.id else { continue }
                        try await store.storeEmbedding(
                            memoryID: item.id, space: space, vector: result.vector)
                    }
                }
                try await store.refreshSpaceCounts()
                try await store.activateSpace(space, requireComplete: false)
            } catch is CancellationError {
                return
            } catch {
                log(error)
            }
        }
    }

    private func indexNaturalLanguageChunks(
        store: MemoryStore, ids: [UUID]? = nil
    ) async {
        guard !Task.isCancelled, !isPrimaryEmbeddingAvailable else { return }
        let models = NaturalLanguageEmbedder.availableModels()
        guard !models.isEmpty else { return }

        let chunks: [ConversationChunk]
        if let ids {
            chunks = (try? await store.chunks(ids: ids)) ?? []
        } else {
            chunks = (try? await store.chunks(limit: 5_000)) ?? []
        }
        guard !chunks.isEmpty else { return }
        let grouped = Dictionary(grouping: chunks) {
            NaturalLanguageEmbedder.model(forText: $0.text)?.id
        }

        for model in models {
            guard !Task.isCancelled else { return }
            guard let candidates = grouped[model.id], !candidates.isEmpty else { continue }
            do {
                let space = try await store.beginSpace(
                    provider: .naturalLanguage,
                    modelID: model.id,
                    dim: model.dimension,
                    version: NaturalLanguageEmbedder.spaceVersion)
                let pending: [ConversationChunk]
                if ids == nil {
                    let missing = Set(try await store.missingChunkIDs(space: space))
                    pending = candidates.filter { missing.contains($0.id) }
                } else {
                    pending = candidates
                }
                guard !pending.isEmpty else {
                    try await store.activateSpace(space, requireComplete: false)
                    continue
                }
                for start in stride(
                    from: 0, to: pending.count, by: MemoryEmbeddingRecipe.maxBatchSize)
                {
                    try Task.checkCancellation()
                    let end = min(
                        start + MemoryEmbeddingRecipe.maxBatchSize, pending.count)
                    let batch = Array(pending[start..<end])
                    let vectors = await naturalLanguage.embed(batch.map(\.text))
                    for (chunk, result) in zip(batch, vectors) {
                        guard let result, result.model.id == model.id else { continue }
                        try await store.storeChunkEmbedding(
                            chunkID: chunk.id, space: space, vector: result.vector)
                    }
                }
                try await store.refreshSpaceCounts()
                try await store.activateSpace(space, requireComplete: false)
            } catch is CancellationError {
                return
            } catch {
                log(error)
            }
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
        await indexChunksIfNeeded(store: store, allowPrimaryLoad: true)
        await indexNaturalLanguage(store: store)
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

        await indexIfNeeded(store: store, allowLoad: true)
        await indexChunksIfNeeded(store: store, allowPrimaryLoad: true)
        await indexNaturalLanguage(store: store)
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
        try await store.refreshSpaceCounts()
    }

    private func indexChunksIfNeeded(
        store: MemoryStore,
        chunkIDs: [UUID]? = nil,
        allowPrimaryLoad: Bool = false
    ) async {
        guard !Task.isCancelled else { return }
        guard MemoryEmbeddingService.isDownloaded(modelID: settings.embeddingModelID)
        else { return }
        if embeddingState != .ready {
            guard allowPrimaryLoad else { return }
            await loadEmbedderIfPossible()
        }
        guard embeddingState == .ready else { return }

        do {
            var space = try await store.activeSpace(
                for: .embeddingGemma,
                modelID: settings.embeddingModelID,
                dim: MemorySettings.embeddingDimension)
            if space == nil {
                await indexIfNeeded(
                    store: store, allowLoad: allowPrimaryLoad)
                space = try await store.activeSpace(
                    for: .embeddingGemma,
                    modelID: settings.embeddingModelID,
                    dim: MemorySettings.embeddingDimension)
            }
            guard let space else { return }
            let ids: [UUID]
            if let chunkIDs {
                ids = chunkIDs
            } else {
                ids = try await store.missingChunkIDs(space: space)
            }
            if !ids.isEmpty {
                try await embedChunks(ids: ids, into: space, store: store)
            }
        } catch {
            log(error)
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
        await indexIfNeeded(store: store, allowLoad: true)
        await indexNaturalLanguageMemories(store: store, ids: [updated.id])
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

    /// Stops an extraction that belongs to the chat being deleted before the
    /// database rows are removed. Cancellation is cooperative; awaiting the
    /// job guarantees it cannot write after the caller wipes its sources.
    private func cancelActiveExtraction(for conversationID: UUID) async {
        deletedConversations.insert(conversationID)
        guard activeExtractionConversationID == conversationID,
            let task = jobTask
        else { return }
        task.cancel()
        await task.value
        self.jobTask = nil
    }

    private func isCurrent(_ expected: Int) -> Bool {
        expected == generation && !isClearing && !Task.isCancelled
    }

    private func log(_ error: Error) {
        #if DEBUG
            print("MEMORY: \(error)")
        #endif
    }
}
