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
    @ObservationIgnored let vectorIndex: NotebookVectorIndex?
    @ObservationIgnored let ingestor: NotebookIngestor?
    @ObservationIgnored let enricher: NotebookEnricher?
    @ObservationIgnored var answerTask: Task<Void, Never>?
    @ObservationIgnored var currentRunID: UUID?
    /// The answer a new attempt replaces: it comes back when the attempt is
    /// stopped before its first word.
    @ObservationIgnored var replacedAnswer: NotebookMessage?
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
        sources.filter { $0.isSelected && $0.isSearchable }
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

    /// The text of a source and the place to show in it. A book is megabytes
    /// of text, so it is read away from the screen.
    func text(of sourceID: UUID, focus: NotebookDocumentFocus?) async -> NotebookDocumentText {
        guard let database else { return NotebookDocumentText() }
        return await Self.readText(sourceID, focus: focus, database: database)
    }

    @concurrent
    nonisolated private static func readText(
        _ sourceID: UUID, focus: NotebookDocumentFocus?, database: NotebookDatabase
    ) async -> NotebookDocumentText {
        let blocks = database.attempt { try $0.fetchBlocks(sourceID: sourceID) } ?? []
        guard let focus else { return NotebookDocumentText(blocks: blocks) }
        if let id = focus.chunkID {
            let chunk = database.attempt { try $0.fetchChunks(ids: [id]) }?[id]?.chunk
            return NotebookDocumentText(blocks: blocks, chunk: chunk, quote: focus.quote)
        }
        let section = database.attempt { try $0.fetchSections(sourceID: sourceID) }?
            .first { $0.ordinal == focus.sectionOrdinal }
        return NotebookDocumentText(blocks: blocks, start: section?.blockFrom)
    }

    @concurrent
    nonisolated static func readSections(
        _ sourceID: UUID, database: NotebookDatabase
    ) async -> [SourceSection] {
        database.attempt { try $0.fetchSections(sourceID: sourceID) } ?? []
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
        messages = Self.withRetry(
            database.attempt { try $0.fetchMessages(notebookID: id) } ?? [])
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

    func enqueueGuide(for source: NotebookSource) {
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
    func save(_ change: (NotebookDatabase) throws -> Void) {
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
