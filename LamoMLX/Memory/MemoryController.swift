import Foundation
import HuggingFace
import Observation
import os

#if os(iOS)
    import UIKit
#endif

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
        case lowMemory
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

    @ObservationIgnored let engine: any InferenceEngineProtocol
    @ObservationIgnored let historyStore: ChatHistoryStore
    @ObservationIgnored let store: MemoryStore?
    @ObservationIgnored let embedding: MemoryEmbeddingService
    @ObservationIgnored let naturalLanguage: NaturalLanguageEmbedder
    /// Buffered local counters. The controller owns one instance so tests and
    /// multiple controllers never share a buffer or a destination store.
    @ObservationIgnored let metrics: MemoryMetrics
    @ObservationIgnored let cache = MemoryEmbeddingCache()
    @ObservationIgnored private let router: MemoryEmbeddingRouter
    @ObservationIgnored let extractionScheduler = MemoryExtractionScheduler()
    var lastSearchDiagnostics: MemorySearchDiagnostics?

    @ObservationIgnored lazy var retriever: MemoryRetriever? = {
        guard let store else { return nil }
        return MemoryRetriever(store: store, router: router, metrics: metrics)
    }()

    @ObservationIgnored lazy var indexer: MemoryIndexer? = {
        guard let store else { return nil }
        return MemoryIndexer(
            store: store,
            embedding: embedding,
            naturalLanguage: naturalLanguage,
            modelID: { [weak self] in
                self?.settings.embeddingModelID ?? MemoryEmbeddingModel.repositoryID
            },
            isPrimaryReady: { [weak self] in self?.embeddingState == .ready },
            onPrimaryReady: { [weak self] in self?.markPrimaryEmbeddingReady() },
            onError: { [weak self] error in self?.log(error) })
    }()
    @ObservationIgnored var jobTask: Task<Void, Never>?
    @ObservationIgnored var idleUnloadTask: Task<Void, Never>?
    @ObservationIgnored var backfillInFlight = false
    @ObservationIgnored var naturalLanguageBackfillStarted = false
    /// Fire-and-forget indexing. `clearAll` cancels and awaits these before
    /// wiping, so a queued write cannot land after the deletion.
    @ObservationIgnored var backgroundTasks: [UUID: Task<Void, Never>] = [:]
    /// Chats deleted during this session. In-flight indexing and extraction
    /// check this set before writing, so a late task cannot resurrect rows.
    @ObservationIgnored var deletedConversations: Set<UUID> = []
    @ObservationIgnored var activeExtractionConversationID: UUID?
    @ObservationIgnored var statsRefreshTask: Task<Void, Never>?
    @ObservationIgnored var isClearing = false
    /// Bumped by destructive operations. Work that started earlier checks the
    /// value before writing and drops its result instead of resurrecting rows.
    @ObservationIgnored var generation = 0
    #if os(macOS)
        @ObservationIgnored private var memoryPressureSource: DispatchSourceMemoryPressure?
    #elseif os(iOS)
        @ObservationIgnored private var memoryPressureTask: Task<Void, Never>?
    #endif

    let idleUnloadDelay: Duration = .seconds(75)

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
        self.router = MemoryEmbeddingRouter(
            embedding: embedding, naturalLanguage: naturalLanguage, cache: cache)
        let openedStore = try? MemoryStore(directory: historyStore.directory)
        self.store = openedStore
        self.metrics = MemoryMetrics(store: openedStore)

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
        #elseif os(iOS)
            memoryPressureTask = Task { @MainActor [weak self] in
                let warnings = NotificationCenter.default.notifications(
                    named: UIApplication.didReceiveMemoryWarningNotification)
                for await _ in warnings.map({ _ in () }) {
                    self?.handleMemoryPressure()
                }
            }
        #endif

        Task { [weak self] in
            await self?.refreshStats()
            self?.resumePendingJobs()
        }
    }

    deinit {
        #if os(macOS)
            memoryPressureSource?.cancel()
        #elseif os(iOS)
            memoryPressureTask?.cancel()
        #endif
    }

    // MARK: - Availability

    var isAvailable: Bool { store != nil }

    /// NaturalLanguage is a fallback for a missing checkpoint, never for an
    /// unloaded one. The file check is authoritative even if `embeddingState`
    /// is stale after an external deletion.
    var isPrimaryEmbeddingAvailable: Bool {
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
}
import Foundation
import os

extension MemoryController {
    // MARK: - Helpers

    /// Runs fire-and-forget indexing that `clearAll` can stop. Untracked tasks
    /// used to outlive a wipe and write deleted rows back into the database.
    func runBackground(_ operation: @escaping @MainActor () async -> Void) {
        guard !isClearing else { return }
        let id = UUID()
        backgroundTasks[id] = Task { @MainActor [weak self] in
            await operation()
            self?.backgroundTasks[id] = nil
        }
    }

    func stopBackgroundWork() async {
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
    func scheduleStatsRefresh() {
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
    func cancelActiveExtraction(for conversationID: UUID) async {
        deletedConversations.insert(conversationID)
        extractionScheduler.reset(conversationID: conversationID)
        guard activeExtractionConversationID == conversationID,
            let task = jobTask
        else { return }
        task.cancel()
        await task.value
        self.jobTask = nil
    }

    func isCurrent(_ expected: Int) -> Bool {
        expected == generation && !isClearing && !Task.isCancelled
    }

    func log(_ error: Error) {
        AppLog.memory.error("\(error, privacy: .public)")
    }
}
import Foundation

extension MemoryController {
    // MARK: - Search

    /// Single read entry point for the memory tool. Keyword matches work
    /// without the embedding model; when one semantic channel is ready, cosine
    /// similarity is blended in. Nothing here is added to the prompt.
    func search(
        query: String,
        limit: Int = 8,
        now: Date = Date()
    ) async -> [MemorySearchResult] {
        guard let retriever = self.retriever else { return [] }
        let response = await retriever.search(
            query: query,
            limit: limit,
            now: now,
            primaryReady: embeddingState == .ready,
            primaryModelID: settings.embeddingModelID)
        var diagnostics = response.diagnostics
        if diagnostics.mode == .keywordOnly {
            diagnostics.keywordReason = MemoryKeywordReason.from(embeddingState)
        }
        lastSearchDiagnostics = diagnostics
        let metrics = self.metrics
        Task {
            await metrics.recordSearch(
                diagnostics, resultCount: response.results.count)
        }
        if response.diagnostics.mode == .embeddingGemma {
            touchEmbedding()
        }
        return response.results
    }

    private func touchEmbedding() {
        embeddingState = .ready
        scheduleIdleUnload()
    }
}
