import Foundation
import GRDB

/// Typed reads and writes over `NotebookDatabase`. Every method is synchronous
/// and thread-safe; callers on the main actor only use the cheap ones, while
/// indexing and retrieval call them from their own actors.
nonisolated extension NotebookDatabase {
    // MARK: - Notebooks

    func fetchNotebooks() throws -> [Notebook] {
        try pool.read { db in
            try Row.fetchAll(
                db, sql: "SELECT * FROM notebooks ORDER BY updated_at DESC"
            ).compactMap(Self.notebook(from:))
        }
    }

    func insert(_ notebook: Notebook) throws {
        try pool.write { db in
            try db.execute(
                sql: """
                    INSERT INTO notebooks (id, title, created_at, updated_at, allows_general)
                    VALUES (?, ?, ?, ?, ?)
                    """,
                arguments: [
                    notebook.id.uuidString, notebook.title,
                    notebook.createdAt.timeIntervalSince1970,
                    notebook.updatedAt.timeIntervalSince1970,
                    notebook.allowsGeneralKnowledge,
                ])
        }
    }

    func update(_ notebook: Notebook) throws {
        try pool.write { db in
            try db.execute(
                sql: """
                    UPDATE notebooks SET title = ?, updated_at = ?, allows_general = ?
                    WHERE id = ?
                    """,
                arguments: [
                    notebook.title, notebook.updatedAt.timeIntervalSince1970,
                    notebook.allowsGeneralKnowledge, notebook.id.uuidString,
                ])
        }
    }

    func touchNotebook(_ id: UUID, at date: Date = Date()) throws {
        try pool.write { db in
            try db.execute(
                sql: "UPDATE notebooks SET updated_at = ? WHERE id = ?",
                arguments: [date.timeIntervalSince1970, id.uuidString])
        }
    }

    /// Deletes the notebook, every row that belongs to it and its files.
    func deleteNotebook(_ id: UUID) throws {
        try pool.write { db in
            try db.execute(
                sql: """
                    DELETE FROM chunks_fts WHERE rowid IN (
                        SELECT c.id FROM chunks c JOIN sources s ON s.id = c.source_id
                        WHERE s.notebook_id = ?)
                    """,
                arguments: [id.uuidString])
            try db.execute(
                sql: "DELETE FROM notebooks WHERE id = ?", arguments: [id.uuidString])
        }
        let folder = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Sources

    func fetchSources(notebookID: UUID) throws -> [NotebookSource] {
        try pool.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM sources WHERE notebook_id = ? ORDER BY created_at",
                arguments: [notebookID.uuidString]
            ).compactMap(Self.source(from:))
        }
    }

    func fetchSource(_ id: UUID) throws -> NotebookSource? {
        try pool.read { db in
            try Row.fetchOne(
                db, sql: "SELECT * FROM sources WHERE id = ?", arguments: [id.uuidString]
            ).flatMap(Self.source(from:))
        }
    }

    /// Sources a relaunch must continue: interrupted mid-pipeline or indexed
    /// by an older pipeline version.
    func fetchUnfinishedSources() throws -> [NotebookSource] {
        try pool.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT * FROM sources
                    WHERE status IN ('queued', 'extracting', 'recognizing', 'indexing')
                       OR (status = 'ready' AND pipeline_version < ?)
                    ORDER BY created_at
                    """,
                arguments: [NotebookPipeline.version]
            ).compactMap(Self.source(from:))
        }
    }

    func insert(_ source: NotebookSource) throws {
        try pool.write { db in
            try Self.insertSource(source, db: db)
        }
    }

    /// Writes what the pipeline finds out about a source. The checkbox, the
    /// user's own title and the guide have other owners: the snapshot of a
    /// source that has been indexing for a minute would undo their changes.
    func updatePipelineState(_ source: NotebookSource) throws {
        try pool.write { db in
            try db.execute(
                sql: """
                    UPDATE sources SET kind = ?,
                        title = CASE WHEN has_own_title THEN title ELSE ? END,
                        file_name = ?, url = ?, sha256 = ?, status = ?, progress = ?,
                        pipeline_version = ?, language = ?, page_count = ?, token_count = ?,
                        error = ?, ocr_mode = ?
                    WHERE id = ?
                    """,
                arguments: [
                    source.kind.rawValue, source.title, source.fileName, source.url,
                    source.sha256, source.status.rawValue, source.progress,
                    source.pipelineVersion, source.language, source.pageCount, source.tokenCount,
                    source.error, source.ocrMode.rawValue, source.id.uuidString,
                ])
        }
    }

    /// The title is also searched, so the index gets it too.
    func renameSource(_ id: UUID, to title: String) throws {
        try pool.write { db in
            try db.execute(
                sql: "UPDATE sources SET title = ?, has_own_title = 1 WHERE id = ?",
                arguments: [title, id.uuidString])
            try db.execute(
                sql: """
                    UPDATE chunks_fts SET title = ?
                    WHERE rowid IN (SELECT id FROM chunks WHERE source_id = ?)
                    """,
                arguments: [title, id.uuidString])
        }
    }

    func updateStatus(
        _ id: UUID, status: SourceStatus, progress: Double = 0, error: String? = nil
    ) throws {
        try pool.write { db in
            try db.execute(
                sql: "UPDATE sources SET status = ?, progress = ?, error = ? WHERE id = ?",
                arguments: [status.rawValue, progress, error, id.uuidString])
        }
    }

    func setSelected(_ id: UUID, _ isSelected: Bool) throws {
        try pool.write { db in
            try db.execute(
                sql: "UPDATE sources SET is_selected = ? WHERE id = ?",
                arguments: [isSelected, id.uuidString])
        }
    }

    func setAllSelected(notebookID: UUID, _ isSelected: Bool) throws {
        try pool.write { db in
            try db.execute(
                sql: "UPDATE sources SET is_selected = ? WHERE notebook_id = ?",
                arguments: [isSelected, notebookID.uuidString])
        }
    }

    func sourceExists(notebookID: UUID, sha256: String) throws -> Bool {
        try pool.read { db in
            try Bool.fetchOne(
                db,
                sql: "SELECT EXISTS(SELECT 1 FROM sources WHERE notebook_id = ? AND sha256 = ?)",
                arguments: [notebookID.uuidString, sha256]) ?? false
        }
    }

    func deleteSource(_ source: NotebookSource) throws {
        try pool.write { db in
            try db.execute(
                sql: "DELETE FROM chunks_fts WHERE rowid IN (SELECT id FROM chunks WHERE source_id = ?)",
                arguments: [source.id.uuidString])
            try db.execute(
                sql: "DELETE FROM sources WHERE id = ?", arguments: [source.id.uuidString])
        }
        if let url = fileURL(for: source) {
            try? FileManager.default.removeItem(at: url)
        }
        let pageCache = pageImageDirectory(for: source)
        try? FileManager.default.removeItem(at: pageCache)
    }

    /// Rendered page images for vision answers and the citation preview.
    func pageImageDirectory(for source: NotebookSource) -> URL {
        directory
            .appendingPathComponent(source.notebookID.uuidString, isDirectory: true)
            .appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent(source.id.uuidString, isDirectory: true)
    }

    // MARK: - Document

    /// Replaces the whole structure of a source in one transaction and returns
    /// the ids of the new chunks in chunk order. The guide was written from the
    /// old text and goes with it.
    @discardableResult
    func replaceDocument(
        sourceID: UUID,
        sourceTitle: String,
        pages: [SourcePage],
        blocks: [SourceBlock],
        sections: [SourceSection],
        chunks: [SourceChunk]
    ) throws -> [Int64] {
        let id = sourceID.uuidString
        return try pool.write { db in
            try db.execute(
                sql: "DELETE FROM chunks_fts WHERE rowid IN (SELECT id FROM chunks WHERE source_id = ?)",
                arguments: [id])
            for table in ["chunks", "sections", "blocks", "pages"] {
                try db.execute(
                    sql: "DELETE FROM \(table) WHERE source_id = ?", arguments: [id])
            }
            try db.execute(
                sql: "DELETE FROM vectors WHERE source_id = ?", arguments: [id])
            try db.execute(
                sql: """
                    UPDATE sources SET summary = NULL, summary_model_id = NULL,
                        topics_json = '[]', questions_json = '[]'
                    WHERE id = ?
                    """, arguments: [id])
            let title =
                try String.fetchOne(
                    db, sql: "SELECT title FROM sources WHERE id = ? AND has_own_title",
                    arguments: [id]) ?? sourceTitle

            for page in pages {
                try db.execute(
                    sql: """
                        INSERT INTO pages (source_id, idx, width, height, origin, quality, has_visual)
                        VALUES (?, ?, ?, ?, ?, ?, ?)
                        """,
                    arguments: [
                        id, page.index, page.width, page.height, page.origin.rawValue,
                        page.quality, page.hasVisualContent,
                    ])
            }
            for (ordinal, block) in blocks.enumerated() {
                try db.execute(
                    sql: """
                        INSERT INTO blocks (source_id, ord, kind, level, text, page, box_json, confidence)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                        """,
                    arguments: [
                        id, ordinal, block.kind.rawValue, block.level, block.text, block.page,
                        block.box.map(NotebookJSON.encode), block.confidence,
                    ])
            }
            for section in sections {
                try db.execute(
                    sql: """
                        INSERT INTO sections (source_id, ord, parent_ord, title, level, page_from,
                            page_to, block_from, block_to, summary, summary_model_id)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """,
                    arguments: [
                        id, section.ordinal, section.parentOrdinal, section.title, section.level,
                        section.pageFrom, section.pageTo, section.blockFrom, section.blockTo,
                        section.summary, section.summaryModelID,
                    ])
            }
            var ids: [Int64] = []
            ids.reserveCapacity(chunks.count)
            for chunk in chunks {
                try db.execute(
                    sql: """
                        INSERT INTO chunks (source_id, ord, section_ord, kind, text, heading_path,
                            page_from, page_to, block_from, block_to, tokens, boxes_json)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """,
                    arguments: [
                        id, chunk.ordinal, chunk.sectionOrdinal, chunk.kind.rawValue, chunk.text,
                        chunk.headingPath, chunk.pageFrom, chunk.pageTo, chunk.blockFrom,
                        chunk.blockTo, chunk.tokens, NotebookJSON.encode(chunk.boxes),
                    ])
                let rowID = db.lastInsertedRowID
                ids.append(rowID)
                try db.execute(
                    sql: "INSERT INTO chunks_fts (rowid, text, heading, title) VALUES (?, ?, ?, ?)",
                    arguments: [rowID, chunk.text, chunk.headingPath, title])
            }
            return ids
        }
    }

    func fetchPages(sourceID: UUID) throws -> [SourcePage] {
        try pool.read { db in
            try Row.fetchAll(
                db, sql: "SELECT * FROM pages WHERE source_id = ? ORDER BY idx",
                arguments: [sourceID.uuidString]
            ).map { row in
                SourcePage(
                    index: row["idx"], width: row["width"], height: row["height"],
                    origin: PageOrigin(rawValue: row["origin"]) ?? .plain,
                    quality: row["quality"], hasVisualContent: row["has_visual"])
            }
        }
    }

    func fetchBlocks(sourceID: UUID, pages: ClosedRange<Int>? = nil) throws -> [SourceBlock] {
        try pool.read { db in
            let rows: [Row]
            if let pages {
                rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT * FROM blocks WHERE source_id = ? AND page BETWEEN ? AND ?
                        ORDER BY ord
                        """,
                    arguments: [sourceID.uuidString, pages.lowerBound, pages.upperBound])
            } else {
                rows = try Row.fetchAll(
                    db, sql: "SELECT * FROM blocks WHERE source_id = ? ORDER BY ord",
                    arguments: [sourceID.uuidString])
            }
            return rows.map(Self.block(from:))
        }
    }

    func fetchSections(sourceID: UUID) throws -> [SourceSection] {
        try pool.read { db in
            try Row.fetchAll(
                db, sql: "SELECT * FROM sections WHERE source_id = ? ORDER BY ord",
                arguments: [sourceID.uuidString]
            ).map(Self.section(from:))
        }
    }

    func updateSectionSummary(
        sourceID: UUID, ordinal: Int, summary: String, modelID: String
    ) throws {
        try pool.write { db in
            try db.execute(
                sql: """
                    UPDATE sections SET summary = ?, summary_model_id = ?
                    WHERE source_id = ? AND ord = ?
                    """,
                arguments: [summary, modelID, sourceID.uuidString, ordinal])
        }
    }

    func updateSourceGuide(
        sourceID: UUID, summary: String, topics: [String], questions: [String], modelID: String
    ) throws {
        try pool.write { db in
            try db.execute(
                sql: """
                    UPDATE sources SET summary = ?, topics_json = ?, questions_json = ?,
                        summary_model_id = ?
                    WHERE id = ?
                    """,
                arguments: [
                    summary, NotebookJSON.encode(topics), NotebookJSON.encode(questions),
                    modelID, sourceID.uuidString,
                ])
        }
    }

    // MARK: - Chunks

    func fetchChunks(ids: [Int64]) throws -> [Int64: RetrievedChunk] {
        guard !ids.isEmpty else { return [:] }
        return try pool.read { db in
            let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT c.*, s.title AS source_title, s.kind AS source_kind
                    FROM chunks c JOIN sources s ON s.id = c.source_id
                    WHERE c.id IN (\(placeholders))
                    """,
                arguments: StatementArguments(ids))
            var result: [Int64: RetrievedChunk] = [:]
            for row in rows {
                if let chunk = Self.retrieved(from: row) {
                    result[chunk.id] = chunk
                }
            }
            return result
        }
    }

    func fetchChunks(sourceID: UUID) throws -> [RetrievedChunk] {
        try pool.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT c.*, s.title AS source_title, s.kind AS source_kind
                    FROM chunks c JOIN sources s ON s.id = c.source_id
                    WHERE c.source_id = ? ORDER BY c.ord
                    """,
                arguments: [sourceID.uuidString]
            ).compactMap(Self.retrieved(from:))
        }
    }

    /// Chunks of one section, in order; used to expand a hit to its section.
    func fetchChunks(sourceID: UUID, sectionOrdinal: Int) throws -> [RetrievedChunk] {
        try pool.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT c.*, s.title AS source_title, s.kind AS source_kind
                    FROM chunks c JOIN sources s ON s.id = c.source_id
                    WHERE c.source_id = ? AND c.section_ord = ? ORDER BY c.ord
                    """,
                arguments: [sourceID.uuidString, sectionOrdinal]
            ).compactMap(Self.retrieved(from:))
        }
    }

    /// Chunks that start on the given pages, for navigation questions.
    func fetchChunks(sourceID: UUID, pages: ClosedRange<Int>) throws -> [RetrievedChunk] {
        try pool.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT c.*, s.title AS source_title, s.kind AS source_kind
                    FROM chunks c JOIN sources s ON s.id = c.source_id
                    WHERE c.source_id = ? AND c.page_to >= ? AND c.page_from <= ?
                    ORDER BY c.ord
                    """,
                arguments: [sourceID.uuidString, pages.lowerBound, pages.upperBound]
            ).compactMap(Self.retrieved(from:))
        }
    }

    // MARK: - Full-text search

    /// BM25 over chunk text, heading path and source title. `match` must be a
    /// valid FTS5 expression; see `NotebookQuery.ftsExpression`.
    func searchFullText(
        match: String, sourceIDs: [UUID], limit: Int
    ) throws -> [(id: Int64, score: Double)] {
        guard !match.isEmpty, !sourceIDs.isEmpty else { return [] }
        return try pool.read { db in
            let placeholders = Array(repeating: "?", count: sourceIDs.count)
                .joined(separator: ",")
            var arguments: [any DatabaseValueConvertible] = [match]
            arguments.append(contentsOf: sourceIDs.map(\.uuidString))
            arguments.append(limit)
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT c.id AS id, bm25(chunks_fts, 1.0, 0.5, 0.2) AS score
                    FROM chunks_fts JOIN chunks c ON c.id = chunks_fts.rowid
                    WHERE chunks_fts MATCH ? AND c.source_id IN (\(placeholders))
                    ORDER BY score LIMIT ?
                    """,
                arguments: StatementArguments(arguments))
            // bm25() is negative; smaller is better. Flip the sign.
            return rows.map { (id: $0["id"], score: -($0["score"] as Double)) }
        }
    }

    /// In how many passages of the sources every word occurs, in any form.
    func passageCounts(of words: [String], sourceIDs: [UUID]) throws -> [String: Int] {
        guard !words.isEmpty, !sourceIDs.isEmpty else { return [:] }
        return try pool.read { db in
            let placeholders = Array(repeating: "?", count: sourceIDs.count)
                .joined(separator: ",")
            let statement = try db.cachedStatement(
                sql: """
                    SELECT COUNT(*) FROM chunks_fts JOIN chunks c ON c.id = chunks_fts.rowid
                    WHERE chunks_fts MATCH ? AND c.source_id IN (\(placeholders))
                    """)
            var counts: [String: Int] = [:]
            for word in words {
                counts[word] = try Int.fetchOne(
                    statement,
                    arguments: StatementArguments(
                        [NotebookQuery.ftsTerm(word)] + sourceIDs.map(\.uuidString)))
            }
            return counts
        }
    }

    func passageCount(sourceIDs: [UUID]) throws -> Int {
        guard !sourceIDs.isEmpty else { return 0 }
        return try pool.read { db in
            let placeholders = Array(repeating: "?", count: sourceIDs.count)
                .joined(separator: ",")
            return try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM chunks WHERE source_id IN (\(placeholders))",
                arguments: StatementArguments(sourceIDs.map(\.uuidString))) ?? 0
        }
    }

    // MARK: - Vectors

    func spaceID(provider: String, modelID: String, dim: Int, recipe: Int) throws -> Int64 {
        try pool.write { db in
            if let id = try Int64.fetchOne(
                db,
                sql: """
                    SELECT id FROM spaces
                    WHERE provider = ? AND model_id = ? AND dim = ? AND recipe_version = ?
                    """,
                arguments: [provider, modelID, dim, recipe])
            {
                return id
            }
            try db.execute(
                sql: "INSERT INTO spaces (provider, model_id, dim, recipe_version) VALUES (?, ?, ?, ?)",
                arguments: [provider, modelID, dim, recipe])
            return db.lastInsertedRowID
        }
    }

    func insertVectors(
        _ items: [(ownerKind: String, ownerID: String, sourceID: UUID, vector: [Float])],
        spaceID: Int64
    ) throws {
        guard !items.isEmpty else { return }
        try pool.write { db in
            for item in items {
                try db.execute(
                    sql: """
                        INSERT OR REPLACE INTO vectors (owner_kind, owner_id, source_id, space_id, vector)
                        VALUES (?, ?, ?, ?, ?)
                        """,
                    arguments: [
                        item.ownerKind, item.ownerID, item.sourceID.uuidString, spaceID,
                        VectorCodec.encode(item.vector),
                    ])
            }
        }
    }

    func fetchVectors(
        sourceIDs: [UUID], spaceID: Int64, ownerKind: String, dim: Int
    ) throws -> [(ownerID: String, sourceID: UUID, vector: [Float])] {
        guard !sourceIDs.isEmpty else { return [] }
        return try pool.read { db in
            let placeholders = Array(repeating: "?", count: sourceIDs.count)
                .joined(separator: ",")
            var arguments: [any DatabaseValueConvertible] = [spaceID, ownerKind]
            arguments.append(contentsOf: sourceIDs.map(\.uuidString))
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT owner_id, source_id, vector FROM vectors
                    WHERE space_id = ? AND owner_kind = ? AND source_id IN (\(placeholders))
                    """,
                arguments: StatementArguments(arguments))
            return rows.compactMap { row in
                let data: Data = row["vector"]
                guard let vector = VectorCodec.decode(data, dim: dim),
                    let source = UUID(uuidString: row["source_id"])
                else { return nil }
                return (ownerID: row["owner_id"], sourceID: source, vector: vector)
            }
        }
    }

    /// Spaces that hold vectors of the given owner kind for these sources.
    func spaces(
        sourceIDs: [UUID], ownerKind: String
    ) throws -> [(id: Int64, space: EmbeddingSpace, sourceIDs: [UUID])] {
        guard !sourceIDs.isEmpty else { return [] }
        return try pool.read { db in
            let placeholders = Array(repeating: "?", count: sourceIDs.count)
                .joined(separator: ",")
            var arguments: [any DatabaseValueConvertible] = [ownerKind]
            arguments.append(contentsOf: sourceIDs.map(\.uuidString))
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT DISTINCT v.space_id AS id, v.source_id AS source_id, s.provider AS provider,
                        s.model_id AS model_id, s.dim AS dim, s.recipe_version AS recipe
                    FROM vectors v JOIN spaces s ON s.id = v.space_id
                    WHERE v.owner_kind = ? AND v.source_id IN (\(placeholders))
                    """,
                arguments: StatementArguments(arguments))
            var order: [Int64] = []
            var spaces: [Int64: EmbeddingSpace] = [:]
            var members: [Int64: [UUID]] = [:]
            for row in rows {
                let id: Int64 = row["id"]
                guard let provider = EmbeddingSpace.Provider(rawValue: row["provider"]),
                    let source = UUID(uuidString: row["source_id"])
                else { continue }
                if spaces[id] == nil {
                    order.append(id)
                    spaces[id] = EmbeddingSpace(
                        provider: provider, modelID: row["model_id"], dimension: row["dim"],
                        recipe: row["recipe"])
                }
                members[id, default: []].append(source)
            }
            return order.compactMap { id in
                spaces[id].map { (id: id, space: $0, sourceIDs: members[id] ?? []) }
            }
        }
    }

    func vectorCount(sourceID: UUID, spaceID: Int64, ownerKind: String) throws -> Int {
        try pool.read { db in
            try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM vectors
                    WHERE source_id = ? AND space_id = ? AND owner_kind = ?
                    """,
                arguments: [sourceID.uuidString, spaceID, ownerKind]) ?? 0
        }
    }

    // MARK: - Messages

    func fetchMessages(notebookID: UUID) throws -> [NotebookMessage] {
        try pool.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM messages WHERE notebook_id = ? ORDER BY created_at",
                arguments: [notebookID.uuidString]
            ).compactMap(Self.message(from:))
        }
    }

    func upsert(_ message: NotebookMessage) throws {
        try pool.write { db in
            try db.execute(
                sql: """
                    INSERT OR REPLACE INTO messages (id, notebook_id, role, text, reasoning,
                        citations_json, mode, fallback_json, model_id, tps, error, created_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    message.id.uuidString, message.notebookID.uuidString, message.role.rawValue,
                    message.text, message.reasoning, NotebookJSON.encode(message.citations),
                    message.mode?.rawValue, NotebookJSON.encode(message.fallbackPassages),
                    message.modelID, message.tokensPerSecond, message.errorMessage,
                    message.createdAt.timeIntervalSince1970,
                ])
        }
    }

    func deleteMessage(_ id: UUID) throws {
        try pool.write { db in
            try db.execute(sql: "DELETE FROM messages WHERE id = ?", arguments: [id.uuidString])
        }
    }

    func deleteMessages(notebookID: UUID) throws {
        try pool.write { db in
            try db.execute(
                sql: "DELETE FROM messages WHERE notebook_id = ?",
                arguments: [notebookID.uuidString])
        }
    }

    // MARK: - Notes

    func fetchNotes(notebookID: UUID) throws -> [NotebookNote] {
        try pool.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM notes WHERE notebook_id = ? ORDER BY created_at DESC",
                arguments: [notebookID.uuidString]
            ).compactMap { row in
                guard let id = UUID(uuidString: row["id"]),
                    let notebook = UUID(uuidString: row["notebook_id"])
                else { return nil }
                return NotebookNote(
                    id: id, notebookID: notebook, title: row["title"], body: row["body"],
                    citations: NotebookJSON.decode(
                        [NotebookCitation].self, row["citations_json"]) ?? [],
                    createdAt: Date(timeIntervalSince1970: row["created_at"]))
            }
        }
    }

    func upsert(_ note: NotebookNote) throws {
        try pool.write { db in
            try db.execute(
                sql: """
                    INSERT OR REPLACE INTO notes (id, notebook_id, title, body, citations_json, created_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    note.id.uuidString, note.notebookID.uuidString, note.title, note.body,
                    NotebookJSON.encode(note.citations), note.createdAt.timeIntervalSince1970,
                ])
        }
    }

    func deleteNote(_ id: UUID) throws {
        try pool.write { db in
            try db.execute(sql: "DELETE FROM notes WHERE id = ?", arguments: [id.uuidString])
        }
    }

    // MARK: - Row mapping

    private static func notebook(from row: Row) -> Notebook? {
        guard let id = UUID(uuidString: row["id"]) else { return nil }
        return Notebook(
            id: id, title: row["title"],
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"]),
            allowsGeneralKnowledge: row["allows_general"])
    }

    private static func source(from row: Row) -> NotebookSource? {
        guard let id = UUID(uuidString: row["id"]),
            let notebook = UUID(uuidString: row["notebook_id"]),
            let kind = SourceKind(rawValue: row["kind"]),
            let status = SourceStatus(rawValue: row["status"])
        else { return nil }
        return NotebookSource(
            id: id, notebookID: notebook, kind: kind, title: row["title"],
            hasOwnTitle: row["has_own_title"], fileName: row["file_name"], url: row["url"], sha256: row["sha256"],
            status: status, progress: row["progress"],
            pipelineVersion: row["pipeline_version"], language: row["language"],
            pageCount: row["page_count"], tokenCount: row["token_count"],
            summary: row["summary"], summaryModelID: row["summary_model_id"],
            topics: NotebookJSON.decode([String].self, row["topics_json"]) ?? [],
            questions: NotebookJSON.decode([String].self, row["questions_json"]) ?? [],
            error: row["error"], isSelected: row["is_selected"],
            ocrMode: OCRMode(rawValue: row["ocr_mode"] ?? "") ?? .system,
            createdAt: Date(timeIntervalSince1970: row["created_at"]))
    }

    private static func insertSource(_ source: NotebookSource, db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO sources (id, notebook_id, kind, title, file_name, url, sha256, status,
                    progress, pipeline_version, language, page_count, token_count, summary,
                    summary_model_id, topics_json, questions_json, error, is_selected, created_at,
                    ocr_mode)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                source.id.uuidString, source.notebookID.uuidString, source.kind.rawValue,
                source.title, source.fileName, source.url, source.sha256, source.status.rawValue,
                source.progress, source.pipelineVersion, source.language, source.pageCount,
                source.tokenCount, source.summary, source.summaryModelID,
                NotebookJSON.encode(source.topics), NotebookJSON.encode(source.questions),
                source.error, source.isSelected, source.createdAt.timeIntervalSince1970,
                source.ocrMode.rawValue,
            ])
    }

    private static func block(from row: Row) -> SourceBlock {
        SourceBlock(
            kind: BlockKind(rawValue: row["kind"]) ?? .paragraph,
            level: row["level"], text: row["text"], page: row["page"],
            box: NotebookJSON.decode(BlockBox.self, row["box_json"]),
            confidence: row["confidence"])
    }

    private static func section(from row: Row) -> SourceSection {
        SourceSection(
            ordinal: row["ord"], parentOrdinal: row["parent_ord"], title: row["title"],
            level: row["level"], pageFrom: row["page_from"], pageTo: row["page_to"],
            blockFrom: row["block_from"], blockTo: row["block_to"],
            summary: row["summary"], summaryModelID: row["summary_model_id"])
    }

    private static func retrieved(from row: Row) -> RetrievedChunk? {
        guard let source = UUID(uuidString: row["source_id"]) else { return nil }
        let chunk = SourceChunk(
            ordinal: row["ord"], sectionOrdinal: row["section_ord"],
            kind: ChunkKind(rawValue: row["kind"]) ?? .text, text: row["text"],
            headingPath: row["heading_path"], pageFrom: row["page_from"],
            pageTo: row["page_to"], blockFrom: row["block_from"], blockTo: row["block_to"],
            tokens: row["tokens"],
            boxes: NotebookJSON.decode([PageBox].self, row["boxes_json"]) ?? [])
        return RetrievedChunk(
            id: row["id"], sourceID: source, sourceTitle: row["source_title"],
            sourceKind: SourceKind(rawValue: row["source_kind"]) ?? .text,
            chunk: chunk, score: 0, coverage: 0)
    }

    private static func message(from row: Row) -> NotebookMessage? {
        guard let id = UUID(uuidString: row["id"]),
            let notebook = UUID(uuidString: row["notebook_id"]),
            let role = NotebookMessage.Role(rawValue: row["role"])
        else { return nil }
        return NotebookMessage(
            id: id, notebookID: notebook, role: role, text: row["text"],
            reasoning: row["reasoning"],
            citations: NotebookJSON.decode([NotebookCitation].self, row["citations_json"]) ?? [],
            mode: (row["mode"] as String?).flatMap(NotebookAnswerMode.init(rawValue:)),
            fallbackPassages: NotebookJSON.decode(
                [NotebookCitation].self, row["fallback_json"]) ?? [],
            modelID: row["model_id"], tokensPerSecond: row["tps"], errorMessage: row["error"],
            createdAt: Date(timeIntervalSince1970: row["created_at"]))
    }
}
