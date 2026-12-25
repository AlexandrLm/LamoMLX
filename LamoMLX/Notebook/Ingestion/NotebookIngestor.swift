import CryptoKit
import Foundation
import os

/// Status changes the UI listens to.
nonisolated enum IngestionEvent: Sendable {
    case updated(NotebookSource)
    case ready(NotebookSource)
    case failed(NotebookSource)
}

/// Runs the source pipeline one source at a time: extraction, OCR, cleaning,
/// structure, chunks, full-text index and vectors. State is written to the
/// database after every stage, so a relaunch shows the truth and resumes.
actor NotebookIngestor {
    private let database: NotebookDatabase
    private let vectorIndex: NotebookVectorIndex
    private let embedder: NotebookEmbedder
    private var queue: [UUID] = []
    private var worker: Task<Void, Never>?
    private var current: UUID?
    private var cancelled: Set<UUID> = []
    private var handler: (@Sendable (IngestionEvent) -> Void)?

    init(
        database: NotebookDatabase,
        vectorIndex: NotebookVectorIndex,
        embedder: NotebookEmbedder = .shared
    ) {
        self.database = database
        self.vectorIndex = vectorIndex
        self.embedder = embedder
    }

    func setHandler(_ handler: @escaping @Sendable (IngestionEvent) -> Void) {
        self.handler = handler
    }

    var isIdle: Bool { worker == nil && queue.isEmpty }

    func enqueue(_ sourceID: UUID) {
        cancelled.remove(sourceID)
        guard !queue.contains(sourceID), current != sourceID else { return }
        queue.append(sourceID)
        startIfNeeded()
    }

    /// Re-reads a scanned source with the OCR model. The choice is stored on
    /// the source, so later reprocessing keeps it.
    func enqueueAccurateOCR(_ sourceID: UUID) {
        guard var source = database.attempt({ try $0.fetchSource(sourceID) }) else { return }
        source.ocrMode = .model
        source.status = .queued
        source.progress = 0
        source.error = nil
        save(source)
        enqueue(sourceID)
    }

    /// Stops work on a source that is being deleted.
    func cancel(_ sourceID: UUID) {
        queue.removeAll { $0 == sourceID }
        if current == sourceID { cancelled.insert(sourceID) }
    }

    /// Picks up sources interrupted by a relaunch and sources indexed by an
    /// older pipeline.
    func resumeUnfinished() {
        guard let sources = database.attempt({ try $0.fetchUnfinishedSources() }) else { return }
        for source in sources { enqueue(source.id) }
    }

    /// Re-embeds sources that only have system vectors once Gemma is there.
    func upgradeVectors(notebookID: UUID) async {
        await refreshVectors(notebookID: notebookID)
    }

    /// Embeds every ready source that has no vectors in the best space
    /// available now: Gemma once it is downloaded, the system embeddings for
    /// its language after Gemma was removed.
    func refreshVectors(notebookID: UUID) async {
        guard let sources = database.attempt({ try $0.fetchSources(notebookID: notebookID) }) else { return }
        let gemma = await embedder.gemmaReady()
        for source in sources where source.status == .ready {
            let space: EmbeddingSpace?
            if gemma {
                space = NotebookEmbedder.gemmaSpace
            } else {
                let sample = (database.attempt { try $0.fetchChunks(sourceID: source.id) } ?? [])
                    .prefix(6).map(\.chunk.text).joined(separator: "\n")
                space = await embedder.naturalLanguageSpace(for: sample)
            }
            guard let space, let spaceID = try? spaceID(for: space) else { continue }
            let count = (database.attempt { try $0.vectorCount(
                sourceID: source.id, spaceID: spaceID, ownerKind: "chunk") }) ?? 0
            if count == 0 { enqueueEmbedding(source.id) }
        }
    }

    private var embeddingOnly: Set<UUID> = []

    private func enqueueEmbedding(_ sourceID: UUID) {
        embeddingOnly.insert(sourceID)
        enqueue(sourceID)
    }

    private func startIfNeeded() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.drain()
        }
    }

    private func drain() async {
        while !queue.isEmpty {
            let id = queue.removeFirst()
            current = id
            let activity = BackgroundActivity.begin(
                reason: String(localized: "Обработка источника"))
            if embeddingOnly.remove(id) != nil {
                await embedOnly(id)
            } else {
                await process(id)
            }
            activity.end()
            current = nil
            cancelled.remove(id)
        }
        worker = nil
    }

    // MARK: - Pipeline

    private func process(_ id: UUID) async {
        guard var source = database.attempt({ try $0.fetchSource(id) }) else { return }
        do {
            source.status = .extracting
            source.progress = 0
            source.error = nil
            save(source)

            let document = try await extract(&source)
            try checkCancelled(id)

            let cleaned = TextCleaner.clean(document)
            let structure = StructureBuilder.build(cleaned)
            let chunks = Chunker.chunk(blocks: structure.blocks, sections: structure.sections)
            guard !chunks.isEmpty else { throw NotebookIngestionError.empty(source.title) }
            try checkCancelled(id)

            // The extractor falls back to the current title, so a different
            // one came from the page or the metadata of the document.
            if !cleaned.title.isEmpty { source.title = cleaned.title }
            source.pageCount = cleaned.pages.count
            source.tokenCount = chunks.reduce(0) { $0 + $1.tokens }
            source.language = NotebookText.language(
                of: chunks.prefix(12).map(\.text).joined(separator: "\n"))
            source.status = .indexing
            source.progress = 0
            try database.replaceDocument(
                sourceID: id, sourceTitle: source.title, pages: cleaned.pages,
                blocks: structure.blocks, sections: structure.sections, chunks: chunks)
            // Ready for full-text search right away; vectors follow.
            source = save(source)
            await vectorIndex.invalidate(sourceID: id)

            try await embed(&source)
            try checkCancelled(id)

            source.status = .ready
            source.progress = 1
            source.pipelineVersion = NotebookPipeline.version
            handler?(.ready(save(source)))
        } catch is CancellationError {
            return
        } catch NotebookIngestionError.duplicate {
            return
        } catch {
            guard !cancelled.contains(id) else { return }
            AppLog.notebook.error("Source failed: \(error, privacy: .public)")
            source.status = .failed
            source.error = error.localizedDescription
            handler?(.failed(save(source)))
        }
    }

    private func embedOnly(_ id: UUID) async {
        guard var source = database.attempt({ try $0.fetchSource(id) }), source.status == .ready else { return }
        source.status = .indexing
        source.progress = 0
        save(source)
        do {
            try await embed(&source)
        } catch is CancellationError {
        } catch {
            // The source stays searchable by its words.
            AppLog.notebook.error("Vectors were not updated: \(error, privacy: .public)")
        }
        source.status = .ready
        source.progress = 1
        save(source)
    }

    /// Downloads a page again and reads it. Throws while the old text is still
    /// in place.
    func refreshPage(_ id: UUID) async throws {
        guard let source = try database.fetchSource(id), source.kind == .web,
            let url = source.url.flatMap({ URL(string: $0) })
        else { return }
        let result = try await WebSourceExtractor.extract(url: url)
        guard try database.fetchSource(id) != nil else { return }
        _ = try savePage(result.html, of: source)
        try database.updateStatus(id, status: .queued)
        enqueue(id)
    }

    private func savePage(_ html: Data, of source: NotebookSource) throws -> String {
        let folder = database.sourcesDirectory(for: source.notebookID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileName = source.id.uuidString + ".html"
        try html.write(to: folder.appendingPathComponent(fileName), options: .atomic)
        return fileName
    }

    private func extract(_ source: inout NotebookSource) async throws -> ExtractedDocument {
        switch source.kind {
        case .web:
            guard let urlString = source.url, let url = URL(string: urlString) else {
                throw NotebookIngestionError.unreadable(source.title)
            }
            // A saved copy is reused on reprocessing, so an upgraded pipeline
            // does not depend on the page still being online.
            if let file = database.fileURL(for: source),
                FileManager.default.fileExists(atPath: file.path),
                let data = try? Data(contentsOf: file),
                let html = FileTextExtractor.decode(data)
            {
                let text = HTMLStructure.markdown(from: html)
                let title = HTMLStructure.title(from: html)
                return ExtractedDocument(
                    title: title.isEmpty ? source.title : title,
                    blocks: TextStructureParser.parse(text, isMarkdown: true))
            }
            let result = try await WebSourceExtractor.extract(url: url)
            source.fileName = try savePage(result.html, of: source)
            source.url = result.finalURL
            return result.document

        default:
            guard let url = database.fileURL(for: source) else {
                throw NotebookIngestionError.unreadable(source.title)
            }
            let id = source.id
            let snapshot = source
            let database = database
            let handler = handler
            return try await SourceExtractor.extract(
                url: url, kind: source.kind, title: source.title, ocrMode: source.ocrMode
            ) { progress in
                var updated = snapshot
                updated.status = progress.isRecognizing ? .recognizing : .extracting
                updated.progress =
                    Double(progress.page) / Double(max(1, progress.pageCount))
                database.attempt { try $0.updateStatus(id, status: updated.status, progress: updated.progress) }
                handler?(.updated(updated))
            }
        }
    }

    /// Embeds every chunk of the source in the best available space. A
    /// source without vectors still works through full-text search.
    private func embed(_ source: inout NotebookSource) async throws {
        let chunks = try database.fetchChunks(sourceID: source.id)
        guard !chunks.isEmpty else { return }
        let sample = chunks.prefix(6).map(\.chunk.text).joined(separator: "\n")
        // In the background Gemma looks unavailable, and the source would get
        // the weaker system vectors for good.
        await GPUWorkGate.shared.waitUntilResumed()
        try checkCancelled(source.id)
        guard let space = await embedder.preferredSpace(sampleText: sample) else { return }
        let spaceID = try spaceID(for: space)

        let batchSize = 16
        var done = 0
        for start in stride(from: 0, to: chunks.count, by: batchSize) {
            try checkCancelled(source.id)
            let batch = Array(chunks[start..<min(start + batchSize, chunks.count)])
            let titles = batch.map { chunk in
                chunk.chunk.headingPath.isEmpty
                    ? chunk.sourceTitle : chunk.sourceTitle + " › " + chunk.chunk.headingPath
            }
            let texts = batch.map { Self.embeddingText(for: $0.chunk) }
            let vectors: [[Float]?]
            do {
                let embedder = embedder
                vectors = try await GPUWorkGate.shared.performWhenActive {
                    try await embedder.embedDocuments(texts, titles: titles, in: space)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Out of memory mid-way: keep what is stored; FTS still works.
                AppLog.notebook.error("Embedding stopped: \(error, privacy: .public)")
                break
            }
            let items = zip(batch, vectors).compactMap { chunk, vector in
                vector.map {
                    (ownerKind: "chunk", ownerID: String(chunk.id), sourceID: source.id, vector: $0)
                }
            }
            try database.insertVectors(items, spaceID: spaceID)
            done += batch.count
            source.progress = Double(done) / Double(chunks.count)
            if start % (batchSize * 4) == 0 { save(source) }
        }
        await vectorIndex.invalidate(sourceID: source.id)
    }

    /// Tables are embedded as "column: value" lines; the grid syntax is noise
    /// to an embedding model.
    static func embeddingText(for chunk: SourceChunk) -> String {
        guard chunk.kind == .table else { return chunk.text }
        let rows = chunk.text.components(separatedBy: "\n").filter { !$0.contains("---") }
        guard let header = rows.first else { return chunk.text }
        let columns = cells(header)
        return rows.dropFirst().map { row in
            zip(columns, cells(row)).map { "\($0): \($1)" }.joined(separator: "; ")
        }.joined(separator: "\n")
    }

    private static func cells(_ row: String) -> [String] {
        row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func spaceID(for space: EmbeddingSpace) throws -> Int64 {
        try database.spaceID(
            provider: space.provider.rawValue, modelID: space.modelID, dim: space.dimension,
            recipe: space.recipe)
    }

    private func checkCancelled(_ id: UUID) throws {
        if cancelled.contains(id) || Task.isCancelled { throw CancellationError() }
    }

    /// Returns the source as it is stored: with the title, the checkbox and
    /// the guide the pipeline does not own.
    @discardableResult
    private func save(_ source: NotebookSource) -> NotebookSource {
        guard !cancelled.contains(source.id) else { return source }
        database.attempt { try $0.updatePipelineState(source) }
        let stored = database.attempt { try $0.fetchSource(source.id) } ?? source
        handler?(.updated(stored))
        return stored
    }
}

// MARK: - Import

/// Copies a picked file into the notebook and creates its source row.
nonisolated enum SourceImporter {
    static func importFile(
        _ url: URL, notebookID: UUID, database: NotebookDatabase
    ) throws -> NotebookSource {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let name = url.lastPathComponent
        guard let kind = SourceExtractor.kind(for: url) else {
            throw NotebookIngestionError.unsupported(name)
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= SourceExtractor.maxFileBytes else {
            throw NotebookIngestionError.tooLarge(name)
        }
        let hash = try sha256(of: url)
        if try database.sourceExists(notebookID: notebookID, sha256: hash) {
            throw NotebookIngestionError.duplicate(name)
        }

        let id = UUID()
        let folder = database.sourcesDirectory(for: notebookID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "dat" : url.pathExtension.lowercased()
        let fileName = id.uuidString + "." + ext
        let destination = folder.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: url, to: destination)

        let title = url.deletingPathExtension().lastPathComponent
        let source = NotebookSource(
            id: id, notebookID: notebookID, kind: kind, title: title, fileName: fileName,
            sha256: hash)
        try database.insert(source)
        return source
    }

    static func importText(
        _ text: String, title: String, kind: SourceKind = .markdown,
        notebookID: UUID, database: NotebookDatabase
    ) throws -> NotebookSource {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NotebookIngestionError.empty(title) }
        let data = Data(trimmed.utf8)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if try database.sourceExists(notebookID: notebookID, sha256: hash) {
            throw NotebookIngestionError.duplicate(title)
        }
        let id = UUID()
        let folder = database.sourcesDirectory(for: notebookID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileName = id.uuidString + ".md"
        try data.write(to: folder.appendingPathComponent(fileName))
        let source = NotebookSource(
            id: id, notebookID: notebookID, kind: kind, title: title, fileName: fileName,
            sha256: hash)
        try database.insert(source)
        return source
    }

    static func importLink(
        _ string: String, notebookID: UUID, database: NotebookDatabase
    ) throws -> NotebookSource {
        var value = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.contains("://") { value = "https://" + value }
        guard let url = URL(string: value), url.host() != nil, NetworkSafety.isAllowed(url)
        else { throw NotebookIngestionError.unsupported(string) }
        let key = ToolSupport.canonicalKey(for: url)
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        if try database.sourceExists(notebookID: notebookID, sha256: hash) {
            throw NotebookIngestionError.duplicate(url.host() ?? string)
        }
        let source = NotebookSource(
            notebookID: notebookID, kind: .web, title: url.host() ?? value,
            url: url.absoluteString, sha256: hash)
        try database.insert(source)
        return source
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Background time

/// Keeps a long extraction alive for a short while after the app leaves the
/// foreground (iOS) and out of App Nap (macOS).
nonisolated final class BackgroundActivity: @unchecked Sendable {
    private let token: NSObjectProtocol

    private init(token: NSObjectProtocol) {
        self.token = token
    }

    static func begin(reason: String) -> BackgroundActivity {
        BackgroundActivity(
            token: ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: reason))
    }

    func end() {
        ProcessInfo.processInfo.endActivity(token)
    }
}
