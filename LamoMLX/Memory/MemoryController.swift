import Foundation
import HuggingFace
import Observation
import os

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

    @ObservationIgnored let engine: any InferenceEngineProtocol
    @ObservationIgnored let historyStore: ChatHistoryStore
    @ObservationIgnored let store: MemoryStore?
    @ObservationIgnored let embedding: MemoryEmbeddingService
    @ObservationIgnored let naturalLanguage: NaturalLanguageEmbedder
    @ObservationIgnored let cache = MemoryEmbeddingCache()
    @ObservationIgnored private let router: MemoryEmbeddingRouter
    @ObservationIgnored let extractionScheduler = MemoryExtractionScheduler()
    var lastSearchDiagnostics: MemorySearchDiagnostics?

    @ObservationIgnored lazy var retriever: MemoryRetriever? = {
        guard let store else { return nil }
        return MemoryRetriever(store: store, router: router)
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
