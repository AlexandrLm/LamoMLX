import Foundation
import Observation
import os

#if os(iOS)
    import UIKit
#endif

/// UI facade of the notebook mode. Owns the notebook database, the ingestion
/// queue and the enricher; borrows the loaded model from `ChatModel`, which
/// stays the single owner of downloading and loading checkpoints.
@MainActor
@Observable
final class NotebookController {
    // MARK: - State

    var notebooks: [Notebook] = []
    var currentID: UUID?
    var sources: [NotebookSource] = []
    var messages: [NotebookMessage] = []
    var notes: [NotebookNote] = []
    var draft = ""
    var isAnswering = false
    var isStopping = false
    /// What the pipeline is doing before the first token ("Ищу в источниках…").
    var status: String?
    /// A transient message: an import failed, a duplicate was skipped.
    var notice: String?
    /// Database could not be opened; the notebook screen shows it.
    var storageError: String?
    /// Companion models (embeddings, reranker, OCR) are downloaded and
    /// removed through the shared library, beside the chat checkpoints.
    let library: ModelLibrary
    var isEmbeddingModelDownloaded: Bool { library.isDownloaded(.embedding) }
    var isRerankerDownloaded: Bool { library.isDownloaded(.reranker) }
    var isOCRModelDownloaded: Bool { library.isDownloaded(.documentOCR) }
    /// Sources whose guide is being written right now.
    var enrichingSourceIDs: Set<UUID> = []

    let chat: ChatModel
    /// The spoken overview of the open notebook.
    let audio: AudioOverviewController
    @ObservationIgnored let database: NotebookDatabase?
    @ObservationIgnored private let vectorIndex: NotebookVectorIndex?
    @ObservationIgnored private let ingestor: NotebookIngestor?
    @ObservationIgnored private let enricher: NotebookEnricher?
    @ObservationIgnored private var answerTask: Task<Void, Never>?
    @ObservationIgnored private var currentRunID: UUID?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    /// Background summaries on a phone run only while charging; the user can
    /// start them for one source by hand.
    static let backgroundGuidesKey = "notebook.backgroundGuides.v1"
    var backgroundGuidesEnabled: Bool {
        didSet {
            UserDefaults.standard.set(backgroundGuidesEnabled, forKey: Self.backgroundGuidesKey)
            refreshEnrichment()
        }
    }

    static let rerankerEnabledKey = "notebook.rerankerEnabled.v1"
    var rerankerEnabled: Bool {
        didSet { UserDefaults.standard.set(rerankerEnabled, forKey: Self.rerankerEnabledKey) }
    }

    init(chat: ChatModel, library: ModelLibrary, database: NotebookDatabase? = nil) {
        self.chat = chat
        self.library = library
        backgroundGuidesEnabled =
            (UserDefaults.standard.object(forKey: Self.backgroundGuidesKey) as? Bool) ?? true
        rerankerEnabled =
            (UserDefaults.standard.object(forKey: Self.rerankerEnabledKey) as? Bool) ?? true

        let resolved: NotebookDatabase?
        if let database {
            resolved = database
        } else {
            do {
                resolved = try NotebookDatabase(directory: NotebookDatabase.defaultDirectory())
            } catch {
                resolved = nil
                storageError = error.localizedDescription
                AppLog.notebook.error("Notebooks did not open: \(error, privacy: .public)")
            }
        }
        self.database = resolved
        audio = AudioOverviewController(chat: chat, database: resolved)
        if let resolved {
            let index = NotebookVectorIndex(database: resolved)
            vectorIndex = index
            ingestor = NotebookIngestor(database: resolved, vectorIndex: index)
            enricher = NotebookEnricher(database: resolved)
            notebooks = resolved.attempt { try $0.fetchNotebooks() } ?? []
            Task { await self.startBackgroundWork() }
            library.observeCompanions { [weak self] companion, downloaded in
                self?.companionChanged(companion, downloaded: downloaded)
            }
        } else {
            vectorIndex = nil
            ingestor = nil
            enricher = nil
        }
    }

    private func startBackgroundWork() async {
        await ingestor?.setHandler { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event) }
        }
        await enricher?.setHandler { [weak self] sourceID in
            Task { @MainActor [weak self] in self?.enrichmentFinished(sourceID) }
        }
        await ingestor?.resumeUnfinished()
    }

    // MARK: - Derived

    var current: Notebook? {
        guard let currentID else { return nil }
        return notebooks.first { $0.id == currentID }
    }

    var readySelectedSources: [NotebookSource] {
        sources.filter { $0.isSelected && $0.status == .ready }
    }

    var isProcessingSources: Bool {
        sources.contains { $0.status.isProcessing }
    }

    /// A question can be asked now (suggested questions, topics).
    var canAsk: Bool {
        !isAnswering && !readySelectedSources.isEmpty && !chat.isBusy && !chat.isGenerating
    }

    var canSend: Bool {
        canAsk && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func source(_ id: UUID) -> NotebookSource? {
        sources.first { $0.id == id }
    }

    /// Every chunk of a source in document order, for the text viewer.
    func chunks(of sourceID: UUID) -> [RetrievedChunk] {
        database?.attempt { try $0.fetchChunks(sourceID: sourceID) } ?? []
    }

    /// Questions from the source guides, for the empty chat.
    var suggestedQuestions: [String] {
        Array(readySelectedSources.flatMap(\.questions).prefix(4))
    }

    var profile: NotebookModelProfile {
        NotebookModelProfile.profile(for: chat.variant)
    }

    // MARK: - Notebooks

    @discardableResult
    func createNotebook(title: String? = nil) -> Notebook? {
        guard let database else { return nil }
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notebook = Notebook(
            title: (name?.isEmpty == false ? name : nil) ?? String(localized: "Новый блокнот"))
        do {
            try database.insert(notebook)
            notebooks.insert(notebook, at: 0)
            open(notebook.id)
            return notebook
        } catch {
            showNotice(error.localizedDescription)
            return nil
        }
    }

    func open(_ id: UUID) {
        guard let database, currentID != id || sources.isEmpty else { return }
        stop()
        currentID = id
        sources = database.attempt { try $0.fetchSources(notebookID: id) } ?? []
        messages = database.attempt { try $0.fetchMessages(notebookID: id) } ?? []
        notes = database.attempt { try $0.fetchNotes(notebookID: id) } ?? []
        audio.open(current)
        draft = ""
        status = nil
        Task {
            await chat.engine.resetGroundedSession()
            await ingestor?.upgradeVectors(notebookID: id)
        }
        refreshEnrichment()
    }

    /// Leaving the notebook frees its KV cache for the chat.
    func close() {
        stop()
        currentID = nil
        sources = []
        messages = []
        notes = []
        audio.open(nil)
        Task { await chat.engine.resetGroundedSession() }
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = notebooks.firstIndex(where: { $0.id == id }) else {
            return
        }
        notebooks[index].title = trimmed
        notebooks[index].updatedAt = Date()
        save { try $0.update(notebooks[index]) }
    }

    func setAllowsGeneralKnowledge(_ value: Bool) {
        guard let index = notebooks.firstIndex(where: { $0.id == currentID }) else { return }
        notebooks[index].allowsGeneralKnowledge = value
        save { try $0.update(notebooks[index]) }
    }

    func deleteNotebook(_ id: UUID) {
        guard let database else { return }
        if currentID == id { close() }
        audio.forget(id)
        Task {
            if let sources = database.attempt({ try $0.fetchSources(notebookID: id) }) {
                for source in sources {
                    await ingestor?.cancel(source.id)
                    await enricher?.cancel(source.id)
                    await vectorIndex?.invalidate(sourceID: source.id)
                }
            }
            save { try $0.deleteNotebook(id) }
        }
        notebooks.removeAll { $0.id == id }
    }

    // MARK: - Sources

    /// Adds things that came from outside the window (Shortcuts, the share
    /// sheet) to any notebook, open or not. What is already there is skipped.
    /// Returns how many sources were added; throws when none could be.
    @discardableResult
    func add(_ items: [SharedItem], to notebookID: UUID) throws -> Int {
        guard let database, notebooks.contains(where: { $0.id == notebookID }) else {
            throw NotebookSharingError.missingNotebook
        }
        var added = 0
        var failure: (any Error)?
        for item in items {
            do {
                let source: NotebookSource
                switch item {
                case .file(let url):
                    source = try SourceImporter.importFile(
                        url, notebookID: notebookID, database: database)
                case .link(let link):
                    source = try SourceImporter.importLink(
                        link, notebookID: notebookID, database: database)
                case .text(let text):
                    source = try SourceImporter.importText(
                        text, title: SharedItem.title(for: text), notebookID: notebookID,
                        database: database)
                }
                added += 1
                if notebookID == currentID { sources.append(source) }
                Task { await ingestor?.enqueue(source.id) }
            } catch {
                failure = error
            }
        }
        if let failure {
            guard added > 0 else { throw failure }
            showNotice(failure.localizedDescription)
        }
        if let index = notebooks.firstIndex(where: { $0.id == notebookID }) {
            notebooks[index].updatedAt = Date()
            save { try $0.update(notebooks[index]) }
        }
        return added
    }

    func addFiles(_ urls: [URL]) {
        guard let database, let notebookID = currentID else { return }
        for url in urls {
            do {
                let source = try SourceImporter.importFile(
                    url, notebookID: notebookID, database: database)
                sources.append(source)
                Task { await ingestor?.enqueue(source.id) }
            } catch {
                showNotice(error.localizedDescription)
            }
        }
        touch()
    }

    func addLink(_ string: String) {
        guard let database, let notebookID = currentID else { return }
        do {
            let source = try SourceImporter.importLink(
                string, notebookID: notebookID, database: database)
            sources.append(source)
            Task { await ingestor?.enqueue(source.id) }
            touch()
        } catch {
            showNotice(error.localizedDescription)
        }
    }

    func addText(title: String, text: String) {
        guard let database, let notebookID = currentID else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let source = try SourceImporter.importText(
                text, title: name.isEmpty ? String(localized: "Текст") : name,
                notebookID: notebookID, database: database)
            sources.append(source)
            Task { await ingestor?.enqueue(source.id) }
            touch()
        } catch {
            showNotice(error.localizedDescription)
        }
    }

    func deleteSource(_ source: NotebookSource) {
        guard let database else { return }
        sources.removeAll { $0.id == source.id }
        Task {
            await ingestor?.cancel(source.id)
            await enricher?.cancel(source.id)
            await vectorIndex?.invalidate(sourceID: source.id)
            save { try $0.deleteSource(source) }
            await chat.engine.resetGroundedSession()
        }
    }

    func retrySource(_ source: NotebookSource) {
        guard let index = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[index].status = .queued
        sources[index].error = nil
        save { try $0.updateStatus(source.id, status: .queued) }
        Task { await ingestor?.enqueue(source.id) }
    }

    func toggleSource(_ id: UUID) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[index].isSelected.toggle()
        save { try $0.setSelected(id, sources[index].isSelected) }
    }

    func selectAllSources(_ selected: Bool) {
        guard let notebookID = currentID else { return }
        for index in sources.indices { sources[index].isSelected = selected }
        save { try $0.setAllSelected(notebookID: notebookID, selected) }
    }

    func sections(of source: NotebookSource) -> [SourceSection] {
        database?.attempt { try $0.fetchSections(sourceID: source.id) } ?? []
    }

    func fileURL(for source: NotebookSource) -> URL? {
        database?.fileURL(for: source)
    }

    private func handle(_ event: IngestionEvent) {
        let source: NotebookSource
        switch event {
        case .updated(let value), .failed(let value):
            source = value
        case .ready(let value):
            source = value
            Task { await chat.engine.resetGroundedSession() }
            enqueueGuide(for: value)
        }
        guard source.notebookID == currentID,
            let index = sources.firstIndex(where: { $0.id == source.id })
        else { return }
        var updated = source
        // The checkbox is the user's; a pipeline snapshot must not undo it.
        updated.isSelected = sources[index].isSelected
        sources[index] = updated
    }

    // MARK: - Asking

    func send() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAnswering, let notebook = current else { return }
        guard !readySelectedSources.isEmpty else {
            showNotice(String(localized: "Отметьте хотя бы один готовый источник."))
            return
        }
        draft = ""
        ask(question, in: notebook)
    }

    func ask(_ question: String) {
        guard !isAnswering, let notebook = current else { return }
        ask(question, in: notebook)
    }

    private func ask(_ question: String, in notebook: Notebook) {
        let history = messages
        let user = NotebookMessage(notebookID: notebook.id, role: .user, text: question)
        let assistant = NotebookMessage(
            notebookID: notebook.id, role: .assistant, text: "", modelID: chat.variant.id)
        messages.append(user)
        messages.append(assistant)
        save { try $0.upsert(user) }
        touch()
        start(question: question, notebook: notebook, history: history, assistantID: assistant.id)
    }

    /// Asks the previous question again, replacing its answer.
    func regenerate(_ messageID: UUID) {
        guard !isAnswering, let notebook = current,
            let index = messages.firstIndex(where: { $0.id == messageID }),
            messages[index].role == .assistant,
            let userIndex = messages[..<index].lastIndex(where: { $0.role == .user })
        else { return }
        let question = messages[userIndex].text
        let history = Array(messages[..<userIndex])
        save { try $0.deleteMessage(messageID) }
        messages[index] = NotebookMessage(
            id: messageID, notebookID: notebook.id, role: .assistant, text: "",
            modelID: chat.variant.id, createdAt: messages[index].createdAt)
        start(question: question, notebook: notebook, history: history, assistantID: messageID)
    }

    func stop() {
        guard answerTask != nil else { return }
        isStopping = true
        answerTask?.cancel()
    }

    func clearConversation() {
        guard let notebookID = currentID, !isAnswering else { return }
        save { try $0.deleteMessages(notebookID: notebookID) }
        messages = []
        Task { await chat.engine.resetGroundedSession() }
    }

    private func start(
        question: String, notebook: Notebook, history: [NotebookMessage], assistantID: UUID
    ) {
        let runID = UUID()
        currentRunID = runID
        isAnswering = true
        isStopping = false
        status = nil
        let sources = sources
        answerTask = Task { [weak self] in
            await self?.answer(
                question: question, notebook: notebook, sources: sources, history: history,
                assistantID: assistantID)
            self?.finish(runID: runID)
        }
    }

    private func answer(
        question: String, notebook: Notebook, sources: [NotebookSource],
        history: [NotebookMessage], assistantID: UUID
    ) async {
        guard let database, let vectorIndex else { return }

        if !chat.isReady {
            status = String(localized: "Загружаю модель…")
            await chat.load()
            guard chat.isReady, !Task.isCancelled else {
                setError(
                    chat.phase.failureMessage ?? String(localized: "Модель не загружена."),
                    for: assistantID)
                return
            }
        }
        // The chat may still be finishing its own answer.
        while chat.isGenerating, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
        }
        guard !Task.isCancelled else { return }

        let variant = chat.variant
        let engine = chat.engine
        let reranker: (any PassageReranking)? =
            rerankerEnabled && RerankerService.isDownloaded() ? RerankerService.shared : nil
        let answerer = NotebookAnswerer(
            database: database,
            retriever: HybridRetriever(
                database: database, vectorIndex: vectorIndex, embedder: .shared,
                reranker: reranker),
            engine: engine)
        let resident = await Self.extraResidentBytes()

        status = String(localized: "Ищу в источниках…")
        let plan = await answerer.plan(
            question: question, notebook: notebook, sources: sources, messages: history,
            variant: variant, extraResidentBytes: resident
        ) { [weak self] text in
            Task { @MainActor [weak self] in self?.status = text }
        }
        guard !Task.isCancelled else { return }
        update(assistantID) { $0.mode = plan.mode }

        guard let request = plan.request else {
            // Nothing relevant: answer without the model and show the nearest
            // places instead.
            update(assistantID) { message in
                message.text = String(
                    localized: "В выбранных источниках ответа на этот вопрос не нашлось.")
                message.fallbackPassages = CitationVerifier.fallback(from: plan.nearest)
            }
            status = nil
            persist(assistantID)
            return
        }

        status = plan.note ?? statusText(for: plan)
        if plan.note != nil {
            update(assistantID) { $0.reasoning = "" }
        }

        var text = ""
        var reasoning = ""
        var pendingText = ""
        var pendingReasoning = ""
        var lastFlush = ContinuousClock.now
        var info: InferenceInfo?

        func flush() {
            if !pendingText.isEmpty {
                text += pendingText
                pendingText = ""
            }
            if !pendingReasoning.isEmpty {
                reasoning += pendingReasoning
                pendingReasoning = ""
            }
            let split = AnswerCleanup.splitReasoning(text)
            let currentText = split.answer
            let currentReasoning =
                split.reasoning.isEmpty ? reasoning : reasoning + split.reasoning
            update(assistantID) { message in
                message.text = currentText
                message.reasoning = currentReasoning
            }
        }

        do {
            for try await event in engine.stream(grounded: request) {
                if Task.isCancelled { break }
                switch event {
                case .text(let chunk):
                    if status != nil, !chunk.isEmpty { status = nil }
                    pendingText += chunk
                case .reasoning(let chunk):
                    if status != nil { status = String(localized: "Думает…") }
                    pendingReasoning += chunk
                case .info(let value):
                    info = value
                case .tool, .restartText:
                    break
                }
                let interval: Duration =
                    text.count > 4_000 ? .milliseconds(80) : .milliseconds(40)
                if lastFlush.duration(to: .now) >= interval {
                    flush()
                    lastFlush = .now
                }
            }
        } catch is CancellationError {
        } catch {
            setError(error.localizedDescription, for: assistantID)
        }
        flush()
        status = nil

        if let info {
            PrefillSpeedStore.record(info, variantID: variant.id)
            update(assistantID) { $0.tokensPerSecond = info.tokensPerSecond }
        }

        // Verification: markers fixed, missing ones added, weak answers get
        // the passages that actually exist in the sources.
        let answer = AnswerCleanup.splitReasoning(text).answer
        let passages = plan.passages
        let verified = await Self.verify(answer: answer, passages: passages)
        let wasStopped = Task.isCancelled
        update(assistantID) { message in
            message.text = verified.text
            message.citations = verified.citations
            // A model that answers with nothing (Spark-1.7B on an absent
            // fact) still gets an honest reply and the nearest passages.
            if verified.text.isEmpty, !wasStopped, message.errorMessage == nil {
                message.text = String(
                    localized: "В выбранных источниках ответа на этот вопрос не нашлось.")
                message.fallbackPassages = CitationVerifier.fallback(from: plan.passages)
                return
            }
            // In full mode every chunk was in the prompt, so "nearest
            // passages" would be arbitrary; elsewhere they are the retrieved ones.
            if verified.needsFallback, plan.mode != .full {
                message.fallbackPassages = CitationVerifier.fallback(from: plan.passages)
            }
        }
        persist(assistantID)
    }

    /// Verification uses Gemma vectors when the encoder is already loaded;
    /// otherwise the lexical check alone.
    nonisolated private static func verify(
        answer: String, passages: [NotebookPassage]
    ) async -> VerifiedAnswer {
        let sentences = CitationVerifier.split(answer).map {
            CitationParser.strippingMarkers($0.text)
        }
        var sentenceVectors: [[Float]]?
        var passageVectors: [Int: [Float]] = [:]
        if !sentences.isEmpty, passages.count <= 24,
            let vectors = await NotebookEmbedder.shared.embedForVerification(
                sentences + passages.map(\.text))
        {
            sentenceVectors = Array(vectors.prefix(sentences.count))
            for (passage, vector) in zip(passages, vectors.dropFirst(sentences.count)) {
                passageVectors[passage.number] = vector
            }
        }
        return CitationVerifier.verify(
            answer: answer, passages: passages, sentenceVectors: sentenceVectors,
            passageVectors: passageVectors)
    }

    private func statusText(for plan: NotebookAnswerPlan) -> String {
        switch plan.mode {
        case .full:
            String(localized: "Читаю источники целиком…")
        case .global:
            String(localized: "Составляю обзор…")
        case .navigation:
            String(localized: "Открываю нужное место…")
        case .retrieval:
            String(localized: "Читаю \(plan.passages.count) фрагм.…")
        case .notFound:
            String(localized: "Ищу в источниках…")
        }
    }

    private func finish(runID: UUID) {
        guard currentRunID == runID else { return }
        // A stopped answer keeps what was written; an empty one disappears.
        if let last = messages.last, last.role == .assistant, last.text.isEmpty,
            last.errorMessage == nil, last.fallbackPassages.isEmpty
        {
            messages.removeLast()
            save { try $0.deleteMessage(last.id) }
        }
        isAnswering = false
        isStopping = false
        status = nil
        answerTask = nil
        currentRunID = nil
        refreshEnrichment()
    }

    private func update(_ id: UUID, _ change: (inout NotebookMessage) -> Void) {
        guard let index = messages.lastIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    private func setError(_ message: String, for id: UUID) {
        update(id) { $0.errorMessage = message }
        persist(id)
    }

    private func persist(_ id: UUID) {
        guard let message = messages.last(where: { $0.id == id }) else { return }
        save { try $0.upsert(message) }
    }

    private func touch() {
        guard let index = notebooks.firstIndex(where: { $0.id == currentID }) else { return }
        notebooks[index].updatedAt = Date()
        save { try $0.touchNotebook(notebooks[index].id) }
        let notebook = notebooks.remove(at: index)
        notebooks.insert(notebook, at: 0)
    }

    nonisolated private static func extraResidentBytes() async -> Int {
        var bytes = 0
        if await TextEmbeddingService.shared.isLoaded { bytes += 350_000_000 }
        if await RerankerService.shared.isLoaded { bytes += 650_000_000 }
        return bytes
    }

    // MARK: - Notes

    func saveNote(from message: NotebookMessage) {
        guard let notebookID = currentID else { return }
        let question = messages.last(where: {
            $0.role == .user && $0.createdAt <= message.createdAt
        })?.text
        let note = NotebookNote(
            notebookID: notebookID,
            title: question.map { StoredConversation.makeTitle(from: $0) }
                ?? String(localized: "Заметка"),
            body: message.text, citations: message.citations)
        notes.insert(note, at: 0)
        save { try $0.upsert(note) }
        showNotice(String(localized: "Сохранено в заметки."))
    }

    func addNote(_ note: NotebookNote) {
        notes.insert(note, at: 0)
        save { try $0.upsert(note) }
    }

    func updateNote(_ note: NotebookNote) {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
        notes[index] = note
        save { try $0.upsert(note) }
    }

    func deleteNote(_ id: UUID) {
        notes.removeAll { $0.id == id }
        save { try $0.deleteNote(id) }
    }

    /// A note becomes a regular source: it is indexed and can be cited.
    func addNoteAsSource(_ note: NotebookNote) {
        guard let database, let notebookID = currentID else { return }
        do {
            let source = try SourceImporter.importText(
                CitationParser.strippingMarkers(note.body), title: note.title, kind: .note,
                notebookID: notebookID, database: database)
            sources.append(source)
            Task { await ingestor?.enqueue(source.id) }
        } catch {
            showNotice(error.localizedDescription)
        }
    }

    // MARK: - Source guides

    /// Writes the guide for one source now, regardless of the power policy.
    func writeGuide(for source: NotebookSource) {
        guard chat.isReady else {
            showNotice(String(localized: "Сначала загрузите модель."))
            return
        }
        enrichingSourceIDs.insert(source.id)
        Task {
            await enricher?.setEngine(chat.engine, modelID: chat.variant.id)
            await enricher?.enqueue(source.id)
        }
    }

    private func enqueueGuide(for source: NotebookSource) {
        guard source.summary == nil, enrichmentAllowed else { return }
        enrichingSourceIDs.insert(source.id)
        Task {
            await enricher?.setEngine(chat.engine, modelID: chat.variant.id)
            await enricher?.enqueue(source.id)
        }
    }

    /// Re-evaluates whether background summaries may run now.
    func refreshEnrichment() {
        guard let enricher else { return }
        let allowed = enrichmentAllowed
        let engine = chat.engine
        let modelID = chat.variant.id
        let pending = sources.filter { $0.status == .ready && $0.summary == nil }
        if allowed {
            for source in pending { enrichingSourceIDs.insert(source.id) }
        }
        Task {
            if allowed {
                await enricher.setEngine(engine, modelID: modelID)
                for source in pending { await enricher.enqueue(source.id) }
            } else {
                await enricher.setEngine(nil, modelID: nil)
            }
        }
    }

    private var enrichmentAllowed: Bool {
        guard backgroundGuidesEnabled, chat.isReady, !isAnswering else { return false }
        let process = ProcessInfo.processInfo
        if process.isLowPowerModeEnabled { return false }
        if process.thermalState == .serious || process.thermalState == .critical { return false }
        #if os(iOS)
            UIDevice.current.isBatteryMonitoringEnabled = true
            let state = UIDevice.current.batteryState
            return state == .charging || state == .full
        #else
            return true
        #endif
    }

    private func enrichmentFinished(_ sourceID: UUID) {
        enrichingSourceIDs.remove(sourceID)
        guard let database, let fresh = database.attempt({ try $0.fetchSource(sourceID) }),
            let index = sources.firstIndex(where: { $0.id == sourceID })
        else { return }
        var updated = fresh
        updated.isSelected = sources[index].isSelected
        sources[index] = updated
    }

    /// Called when the chat model finishes loading or changes.
    func modelStateChanged() {
        refreshEnrichment()
    }

    // MARK: - Optional models

    /// Search embeddings changed: every notebook is re-embedded in the best
    /// space now available (Gemma after a download, system vectors after a
    /// removal), in the background.
    private func companionChanged(_ companion: CompanionModel, downloaded: Bool) {
        guard companion == .embedding, let ingestor else { return }
        let ids = notebooks.map(\.id)
        Task {
            await NotebookEmbedder.shared.resetAvailability()
            await vectorIndex?.invalidateAll()
            for id in ids { await ingestor.refreshVectors(notebookID: id) }
        }
    }

    /// Re-reads a PDF or image source with the OCR model.
    func recognizeAccurately(_ source: NotebookSource) {
        guard isOCRModelDownloaded, source.kind == .pdf || source.kind == .image else { return }
        Task { await ingestor?.enqueueAccurateOCR(source.id) }
        if let index = sources.firstIndex(where: { $0.id == source.id }) {
            sources[index].status = .queued
        }
    }

    // MARK: - Storage

    /// Every change goes through here: when it does not reach the database,
    /// the screen shows something that will be gone after a restart, and the
    /// user has to know.
    private func save(_ change: (NotebookDatabase) throws -> Void) {
        guard let database else { return }
        do {
            try change(database)
        } catch {
            AppLog.notebook.error("Notebook change was not saved: \(error, privacy: .public)")
            showNotice(
                String(localized: "Изменения в блокноте не сохранились: \(error.localizedDescription)"))
        }
    }

    /// The app is quitting: the answer keeps what it has.
    func stopForQuit() async {
        answerTask?.cancel()
        await answerTask?.value
    }

    // MARK: - Notices

    func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func dismissNotice() {
        noticeTask?.cancel()
        notice = nil
    }
}

extension ChatModel.Phase {
    var failureMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}
