import Foundation
import GRDB

/// Transactional storage for memories, provenance, vectors and jobs. The actor
/// serializes writes; GRDB handles SQLite locking and migrations.
actor MemoryStore {
    let database: MemoryDatabase

    init(directory: URL) throws {
        database = try MemoryDatabase(directory: directory)
    }

    init(inMemory: Bool) throws {
        database = try MemoryDatabase(inMemory: inMemory)
    }

    static func inMemory() throws -> MemoryStore {
        try MemoryStore(inMemory: true)
    }

    // MARK: - Writes

    func insert(_ item: MemoryItem, sources: [MemorySource]) throws {
        let contentHash = MemoryContentHash.hash(item.text)
        try database.queue.write { db in
            try Self.insertMemory(db, item, contentHash: contentHash)
            for source in sources {
                try Self.insertSource(db, source)
            }
            try MemoryFTSMirror.replaceFact(db, item: item)
            try Self.refreshSpaceCounts(db)
        }
    }

    func update(_ item: MemoryItem) throws {
        let contentHash = MemoryContentHash.hash(item.text)
        try database.queue.write { db in
            try Self.updateMemory(db, item, contentHash: contentHash)
            guard db.changesCount > 0 else { return }
            try MemoryFTSMirror.replaceFact(db, item: item)
            try Self.refreshSpaceCounts(db)
        }
    }

    /// Rechecks deliberate deletion inside the write transaction. The
    /// consolidation decision may have been made before the user deleted a fact.
    func saveExtracted(
        _ item: MemoryItem, source: MemorySource,
        decision: MemoryDeduplicationDecision, tombstoneKey: String,
        refreshCounts: Bool = true
    ) throws -> MemoryExtractionWrite {
        let hash = MemoryContentHash.hash(item.text)
        return try database.queue.write { db in
            guard try !Self.isTombstoned(db, key: tombstoneKey) else {
                return .tombstoned
            }
            switch decision {
            case .merge:
                try Self.updateMemory(db, item, contentHash: hash)
                guard db.changesCount > 0 else { return .missing }
            case .supersede(let existingID):
                try Self.insertMemory(db, item, contentHash: hash)
                try Self.setStatus(db, .superseded, id: existingID, supersededBy: item.id)
            case .insert, .insertNeedsReview:
                try Self.insertMemory(db, item, contentHash: hash)
            }
            try Self.insertSource(db, source)
            try MemoryFTSMirror.replaceFact(db, item: item)
            if refreshCounts {
                try Self.refreshSpaceCounts(db)
            }
            return .stored
        }
    }

    func addSource(_ source: MemorySource) throws {
        try database.queue.write { db in
            try Self.insertSource(db, source)
        }
    }

    func setPinned(_ pinned: Bool, id: UUID) throws {
        try database.queue.write { db in
            try db.execute(
                sql: "UPDATE memories SET user_pinned = ?, updated_at = ? WHERE id = ?",
                arguments: [pinned ? 1 : 0, Date().timeIntervalSince1970, id.uuidString])
        }
    }

    func setNeedsReview(_ needsReview: Bool, id: UUID) throws {
        try database.queue.write { db in
            try db.execute(
                sql: "UPDATE memories SET needs_review = ?, updated_at = ? WHERE id = ?",
                arguments: [needsReview ? 1 : 0, Date().timeIntervalSince1970, id.uuidString])
        }
    }

    func archive(ids: [UUID]) throws {
        guard !ids.isEmpty else { return }
        try database.queue.write { db in
            for id in ids {
                try db.execute(
                    sql: """
                        UPDATE memories SET status = 'archived', updated_at = ?
                        WHERE id = ? AND user_pinned = 0
                        """,
                    arguments: [Date().timeIntervalSince1970, id.uuidString])
            }
            try Self.refreshSpaceCounts(db)
        }
    }

    /// Expired temporary facts stop participating in retrieval but remain in
    /// the table so their provenance is auditable.
    func archiveExpired(now: Date = Date()) throws {
        try database.queue.write { db in
            try db.execute(
                sql: """
                    UPDATE memories SET status = 'archived', updated_at = ?
                    WHERE status = 'active' AND user_pinned = 0
                      AND expires_at IS NOT NULL AND expires_at <= ?
                    """,
                arguments: [now.timeIntervalSince1970, now.timeIntervalSince1970])
            try Self.refreshSpaceCounts(db)
        }
    }

    func archiveEpisodic(olderThan date: Date, importanceBelow: Double = 0.6) throws {
        try database.queue.write { db in
            try db.execute(
                sql: """
                    UPDATE memories SET status = 'archived', updated_at = ?
                    WHERE status = 'active' AND kind = 'episodic' AND user_pinned = 0
                      AND needs_review = 0 AND importance < ? AND created_at < ?
                    """,
                arguments: [
                    Date().timeIntervalSince1970, importanceBelow,
                    date.timeIntervalSince1970,
                ])
            try Self.refreshSpaceCounts(db)
        }
    }

    func archiveStaleSemantic(olderThan date: Date, importanceBelow: Double = 0.3) throws {
        try database.queue.write { db in
            try db.execute(
                sql: """
                    UPDATE memories SET status = 'archived', updated_at = ?
                    WHERE status = 'active' AND kind = 'semantic' AND user_pinned = 0
                      AND needs_review = 0 AND importance < ?
                      AND COALESCE(last_accessed_at, updated_at) < ?
                    """,
                arguments: [
                    Date().timeIntervalSince1970, importanceBelow,
                    date.timeIntervalSince1970,
                ])
            try Self.refreshSpaceCounts(db)
        }
    }

    /// Keeps a bounded provenance trail per memory. Extra quotes are dropped,
    /// not memories themselves.
    func pruneSources(perMemory limit: Int = 5) throws {
        guard limit > 0 else { return }
        try database.queue.write { db in
            try db.execute(
                sql: """
                    DELETE FROM memory_sources WHERE id IN (
                        SELECT id FROM (
                            SELECT id,
                                   ROW_NUMBER() OVER (
                                       PARTITION BY memory_id
                                       ORDER BY created_at DESC, id DESC
                                   ) AS position
                            FROM memory_sources
                        ) WHERE position > ?
                    )
                    """,
                arguments: [limit])
        }
    }

    func setStatus(_ status: MemoryStatus, id: UUID, supersededBy: UUID? = nil) throws {
        try database.queue.write { db in
            try Self.setStatus(db, status, id: id, supersededBy: supersededBy)
            try Self.refreshSpaceCounts(db)
        }
    }

    private static func setStatus(
        _ db: Database, _ status: MemoryStatus, id: UUID, supersededBy: UUID?
    ) throws {
        try db.execute(
            sql: """
                UPDATE memories
                SET status = ?, superseded_by = ?, updated_at = ?
                WHERE id = ?
                """,
            arguments: [
                status.rawValue, supersededBy?.uuidString,
                Date().timeIntervalSince1970, id.uuidString,
            ])
    }

    /// Deletes a memory and its provenance/vectors. Returns the number of rows
    /// removed so the UI can report a cascade.
    @discardableResult
    func delete(id: UUID, rememberDeletion: Bool = false) throws -> Int {
        try database.queue.write { db in
            guard let normalized = try String.fetchOne(
                db, sql: "SELECT normalized_text FROM memories WHERE id = ?",
                arguments: [id.uuidString])
            else { return 0 }
            if rememberDeletion {
                try Self.addTombstone(db, key: MemoryContentHash.hash(normalized))
            }
            try MemoryFTSMirror.deleteFacts(db, ids: [id.uuidString])
            try db.execute(sql: "DELETE FROM memories WHERE id = ?", arguments: [id.uuidString])
            try Self.refreshSpaceCounts(db)
            return 1
        }
    }

    func deleteAll() throws {
        try database.queue.write { db in
            try db.execute(sql: "DELETE FROM memory_sources")
            try db.execute(sql: "DELETE FROM memory_embeddings")
            try db.execute(sql: "DELETE FROM memory_embedding_spaces")
            try db.execute(sql: "DELETE FROM memory_jobs")
            try MemoryFTSMirror.deleteAllFacts(db)
            try db.execute(sql: "DELETE FROM memories")
            try MemoryFTSMirror.deleteAllChunks(db)
            try db.execute(sql: "DELETE FROM conversation_chunks")
            try db.execute(sql: "DELETE FROM conversation_index_state")
            // The user asked for a clean slate; forgotten facts may be
            // extracted again.
            try db.execute(sql: "DELETE FROM tombstone")
            try db.execute(sql: "DELETE FROM metrics_daily")
        }
        database.vacuum()
    }

    /// Removes this chat's provenance. A memory whose last source came from the
    /// chat is deleted; a memory corroborated by another chat survives.
    @discardableResult
    func removeSources(conversationID: UUID) throws -> Int {
        try database.queue.write { db in
            let memoryIDs = try String.fetchAll(
                db,
                sql: "SELECT DISTINCT memory_id FROM memory_sources WHERE conversation_id = ?",
                arguments: [conversationID.uuidString])
            try db.execute(
                sql: "DELETE FROM memory_sources WHERE conversation_id = ?",
                arguments: [conversationID.uuidString])
            try db.execute(
                sql: """
                    DELETE FROM memory_jobs
                    WHERE conversation_id = ? AND status IN ('pending', 'running')
                    """,
                arguments: [conversationID.uuidString])
            try MemoryFTSMirror.deleteChunks(db, conversationID: conversationID)
            try db.execute(
                sql: "DELETE FROM conversation_chunks WHERE conversation_id = ?",
                arguments: [conversationID.uuidString])
            try db.execute(
                sql: "DELETE FROM conversation_index_state WHERE conversation_id = ?",
                arguments: [conversationID.uuidString])

            var deleted = 0
            for rawID in memoryIDs {
                let remaining = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM memory_sources WHERE memory_id = ?",
                    arguments: [rawID]) ?? 0
                guard remaining == 0 else { continue }
                try MemoryFTSMirror.deleteFacts(db, ids: [rawID])
                try db.execute(sql: "DELETE FROM memories WHERE id = ?", arguments: [rawID])
                deleted += 1
            }
            try Self.refreshSpaceCounts(db)
            return deleted
        }
    }

    func markAccessed(_ ids: [UUID], at date: Date = Date()) throws {
        guard !ids.isEmpty else { return }
        try database.queue.write { db in
            for id in ids {
                try db.execute(
                    sql: "UPDATE memories SET last_accessed_at = ? WHERE id = ?",
                    arguments: [date.timeIntervalSince1970, id.uuidString])
            }
        }
    }

    // MARK: - Reads

    func memory(id: UUID) throws -> MemoryItem? {
        try database.queue.read { db in
            guard let row = try Row.fetchOne(
                db, sql: "SELECT * FROM memories WHERE id = ?", arguments: [id.uuidString])
            else { return nil }
            return try MemoryRow.memory(row)
        }
    }

    func activeMemories(ids: [UUID], now: Date = Date()) throws -> [MemoryItem] {
        guard !ids.isEmpty else { return [] }
        let cutoff = now.timeIntervalSince1970
        return try database.queue.read { db in
            var items: [MemoryItem] = []
            items.reserveCapacity(ids.count)
            for start in stride(from: 0, to: ids.count, by: 500) {
                let end = min(start + 500, ids.count)
                let batch = ids[start..<end].map(\.uuidString)
                let placeholders = Array(repeating: "?", count: batch.count)
                    .joined(separator: ",")
                var arguments: [any DatabaseValueConvertible?] = [cutoff]
                arguments.append(contentsOf: batch)
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT * FROM memories
                        WHERE status = 'active'
                          AND (expires_at IS NULL OR expires_at > ?)
                          AND id IN (\(placeholders))
                        """,
                    arguments: StatementArguments(arguments))
                items.append(contentsOf: try rows.map(MemoryRow.memory))
            }
            return items
        }
    }

    func activeMemories(limit: Int = 5_000, now: Date = Date()) throws -> [MemoryItem] {
        try database.queue.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT * FROM memories
                    WHERE status = 'active'
                      AND (expires_at IS NULL OR expires_at > ?)
                    ORDER BY updated_at DESC
                    LIMIT ?
                    """,
                arguments: [now.timeIntervalSince1970, limit])
            return try rows.map(MemoryRow.memory)
        }
    }

    /// UI listing with optional FTS search. `nil` kind means all kinds.
    func memories(
        search: String = "",
        kind: MemoryKind? = nil,
        status: MemoryStatus? = nil,
        needsReview: Bool? = nil,
        pinned: Bool? = nil,
        limit: Int = 500,
        offset: Int = 0,
        useFTS2: Bool? = nil
    ) throws -> [MemoryItem] {
        let useV2 = useFTS2 ?? MemoryFeatureFlags.current.ftsV2Read
        return try database.queue.read { db in
            var whereClauses: [String] = []
            var arguments: [any DatabaseValueConvertible?] = []
            var join = ""

            // Expired memories remain in the table for provenance, but the UI
            // and retrieval treat them as inactive.
            whereClauses.append("(m.expires_at IS NULL OR m.expires_at > ?)")
            arguments.append(Date().timeIntervalSince1970)

            if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let match = MemoryFTS.matchQuery(for: search)
                guard !match.isEmpty else { return [] }
                let table = useV2 ? "memories_fts2" : "memories_fts"
                join = "JOIN \(table) f ON f.memory_id = m.id"
                whereClauses.append("\(table) MATCH ?")
                arguments.append(match)
            }
            if let kind {
                whereClauses.append("m.kind = ?")
                arguments.append(kind.rawValue)
            }
            if let status {
                whereClauses.append("m.status = ?")
                arguments.append(status.rawValue)
            }
            if let needsReview {
                whereClauses.append("m.needs_review = ?")
                arguments.append(needsReview ? 1 : 0)
            }
            if let pinned {
                whereClauses.append("m.user_pinned = ?")
                arguments.append(pinned ? 1 : 0)
            }

            let filter = whereClauses.isEmpty ? "" : "WHERE " + whereClauses.joined(separator: " AND ")
            arguments.append(max(0, limit))
            arguments.append(max(0, offset))
            let sql = """
                SELECT m.* FROM memories m
                \(join)
                \(filter)
                ORDER BY m.updated_at DESC
                LIMIT ? OFFSET ?
                """
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments))
            return try rows.map(MemoryRow.memory)
        }
    }

    func sources(for memoryID: UUID) throws -> [MemorySource] {
        try database.queue.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT * FROM memory_sources
                    WHERE memory_id = ?
                    ORDER BY created_at ASC
                    """,
                arguments: [memoryID.uuidString])
            return try rows.map(MemoryRow.source)
        }
    }

    func stats() throws -> MemoryStats {
        var stats = try database.queue.read { db in
            let now = Date().timeIntervalSince1970
            let activeFilter = "status = 'active' AND (expires_at IS NULL OR expires_at > ?)"
            var stats = MemoryStats()
            stats.total =
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM memories") ?? 0
            stats.active =
                try Int.fetchOne(
                    db, sql: "SELECT COUNT(*) FROM memories WHERE \(activeFilter)",
                    arguments: [now]) ?? 0
            stats.semantic =
                try Int.fetchOne(
                    db,
                    sql: """
                        SELECT COUNT(*) FROM memories
                        WHERE kind = 'semantic' AND \(activeFilter)
                        """,
                    arguments: [now]) ?? 0
            stats.episodic =
                try Int.fetchOne(
                    db,
                    sql: """
                        SELECT COUNT(*) FROM memories
                        WHERE kind = 'episodic' AND \(activeFilter)
                        """,
                    arguments: [now]) ?? 0
            stats.needsReview =
                try Int.fetchOne(
                    db, sql: "SELECT COUNT(*) FROM memories WHERE needs_review = 1") ?? 0
            stats.pinned =
                try Int.fetchOne(
                    db, sql: "SELECT COUNT(*) FROM memories WHERE user_pinned = 1") ?? 0
            stats.chunks =
                try Int.fetchOne(
                    db, sql: "SELECT COUNT(*) FROM conversation_chunks") ?? 0
            stats.indexedConversations =
                try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(DISTINCT conversation_id) FROM conversation_chunks"
                ) ?? 0
            stats.pendingJobs =
                try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM memory_jobs WHERE status IN ('pending', 'running')"
                ) ?? 0
            stats.failedJobs =
                try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM memory_jobs WHERE status = 'failed'"
                ) ?? 0
            return stats
        }
        stats.databaseBytes = database.fileSize
        return stats
    }

    func activeCount(now: Date = Date()) throws -> Int {
        try database.queue.read { db in
            try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM memories
                    WHERE status = 'active'
                      AND (expires_at IS NULL OR expires_at > ?)
                    """,
                arguments: [now.timeIntervalSince1970]) ?? 0
        }
    }

    /// Exact-key lookup used before creating a duplicate.
    func memory(normalizedText: String) throws -> MemoryItem? {
        try database.queue.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: """
                    SELECT * FROM memories
                    WHERE normalized_text = ? AND status = 'active'
                      AND (expires_at IS NULL OR expires_at > ?)
                    ORDER BY updated_at DESC LIMIT 1
                    """,
                arguments: [normalizedText, Date().timeIntervalSince1970])
            else { return nil }
            return try MemoryRow.memory(row)
        }
    }

    func memory(structuredKey: String, excluding id: UUID) throws -> MemoryItem? {
        try database.queue.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: """
                    SELECT * FROM memories
                    WHERE structured_key = ? AND status = 'active' AND id <> ?
                      AND (expires_at IS NULL OR expires_at > ?)
                    ORDER BY updated_at DESC LIMIT 1
                    """,
                arguments: [
                    structuredKey, id.uuidString, Date().timeIntervalSince1970,
                ])
            else { return nil }
            return try MemoryRow.memory(row)
        }
    }

    /// Full-text search over active memories. The caller owns ranking.
    func searchFTS(
        _ query: String,
        limit: Int = 100,
        now: Date = Date(),
        useFTS2: Bool? = nil
    ) throws -> [MemorySearchHit] {
        try searchFTS(
            matches: MemoryFTS.matchQueries(for: query),
            limit: limit, now: now,
            useFTS2: useFTS2 ?? MemoryFeatureFlags.current.ftsV2Read).hits
    }

    func searchFTS(
        matches: (strict: String, relaxed: String),
        limit: Int,
        now: Date,
        useFTS2: Bool
    ) throws -> (hits: [MemorySearchHit], usedRelaxed: Bool) {
        guard limit > 0, !matches.strict.isEmpty else { return ([], false) }
        let table = useFTS2 ? "memories_fts2" : "memories_fts"
        let bm25 =
            useFTS2
            ? "bm25(memories_fts2, 0.0, 1.0, 0.3)"
            : "bm25(memories_fts, 0.0, 1.0, 1.0, 0.3)"
        return try database.queue.read { db in
            try MemoryFTS.search(matches, limit: limit, id: \.memory.id) { match in
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT m.*, \(bm25) AS bm25_score
                        FROM \(table)
                        JOIN memories m ON m.id = \(table).memory_id
                        WHERE \(table) MATCH ?
                          AND m.status = 'active'
                          AND (m.expires_at IS NULL OR m.expires_at > ?)
                        ORDER BY bm25_score, m.id
                        LIMIT ?
                        """,
                    arguments: [match, now.timeIntervalSince1970, limit])
                return try rows.map { row in
                    MemorySearchHit(
                        memory: try MemoryRow.memory(row),
                        rawBM25: (try? row.decode(Double.self, forColumn: "bm25_score")) ?? 0)
                }
            }
        }
    }

    // MARK: - Row SQL

    private static func insertMemory(
        _ db: Database, _ item: MemoryItem, contentHash: String
    ) throws {
        var arguments = item.arguments
        arguments.append(contentHash)
        try db.execute(
            sql: """
                INSERT INTO memories (
                    id, kind, text, normalized_text, subject, predicate, object, tags,
                    project_id, conversation_id, importance, confidence, status,
                    user_pinned, needs_review, created_at, updated_at, last_accessed_at,
                    expires_at, superseded_by, extraction_version, structured_key,
                    content_hash
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: StatementArguments(arguments))
    }

    private static func updateMemory(
        _ db: Database, _ item: MemoryItem, contentHash: String
    ) throws {
        var arguments = Array(item.arguments.dropFirst())
        arguments.append(contentHash)
        arguments.append(item.id.uuidString)
        try db.execute(
            sql: """
                UPDATE memories SET
                    kind = ?, text = ?, normalized_text = ?, subject = ?, predicate = ?,
                    object = ?, tags = ?, project_id = ?, conversation_id = ?, importance = ?,
                    confidence = ?, status = ?, user_pinned = ?, needs_review = ?,
                    created_at = ?, updated_at = ?, last_accessed_at = ?, expires_at = ?,
                    superseded_by = ?, extraction_version = ?, structured_key = ?,
                    content_hash = ?
                WHERE id = ?
                """,
            arguments: StatementArguments(arguments))
    }

    private static func insertSource(_ db: Database, _ source: MemorySource) throws {
        // The same quote can legitimately corroborate a memory from two
        // different chats. Deduplicate only the same message, otherwise
        // deleting one chat would erase evidence that another chat provided.
        let duplicate = try Int.fetchOne(
            db,
            sql: """
                SELECT COUNT(*) FROM memory_sources
                WHERE memory_id = ? AND quote = ?
                  AND conversation_id IS ? AND message_id IS ?
                """,
            arguments: [
                source.memoryID.uuidString, source.quote,
                source.conversationID?.uuidString, source.messageID?.uuidString,
            ]) ?? 0
        guard duplicate == 0 else { return }
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO memory_sources
                    (id, memory_id, conversation_id, message_id, quote, created_at)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                source.id.uuidString, source.memoryID.uuidString,
                source.conversationID?.uuidString, source.messageID?.uuidString,
                source.quote, source.createdAt.timeIntervalSince1970,
            ])
    }

}

nonisolated enum MemoryExtractionWrite: Equatable, Sendable {
    case stored
    case tombstoned
    case missing
}

/// A decoded FTS hit; `rawBM25` is negative and smaller is better.
nonisolated struct MemorySearchHit: Sendable {
    var memory: MemoryItem
    var rawBM25: Double
}

/// Row decoding shared by the store and its extensions.
nonisolated enum MemoryRow {
    nonisolated static func memory(_ row: Row) throws -> MemoryItem {
        MemoryItem(
            id: try uuid(row, "id"),
            kind: MemoryKind(rawValue: try row.decode(String.self, forColumn: "kind")) ?? .semantic,
            text: try row.decode(String.self, forColumn: "text"),
            normalizedText: try row.decode(String.self, forColumn: "normalized_text"),
            subject: try row.decode(String?.self, forColumn: "subject"),
            predicate: try row.decode(String?.self, forColumn: "predicate"),
            object: try row.decode(String?.self, forColumn: "object"),
            tags: tags(try row.decode(String.self, forColumn: "tags")),
            projectID: try row.decode(String?.self, forColumn: "project_id"),
            conversationID: try optionalUUID(row, "conversation_id"),
            importance: try row.decode(Double.self, forColumn: "importance"),
            confidence: try row.decode(Double.self, forColumn: "confidence"),
            status: MemoryStatus(rawValue: try row.decode(String.self, forColumn: "status"))
                ?? .active,
            userPinned: (try row.decode(Int.self, forColumn: "user_pinned")) != 0,
            needsReview: (try row.decode(Int.self, forColumn: "needs_review")) != 0,
            createdAt: date(try row.decode(Double.self, forColumn: "created_at")),
            updatedAt: date(try row.decode(Double.self, forColumn: "updated_at")),
            lastAccessedAt: optionalDate(row, "last_accessed_at"),
            expiresAt: optionalDate(row, "expires_at"),
            supersededBy: try optionalUUID(row, "superseded_by"),
            extractionVersion: try row.decode(Int.self, forColumn: "extraction_version"))
    }

    nonisolated static func source(_ row: Row) throws -> MemorySource {
        MemorySource(
            id: try uuid(row, "id"),
            memoryID: try uuid(row, "memory_id"),
            conversationID: try optionalUUID(row, "conversation_id"),
            messageID: try optionalUUID(row, "message_id"),
            quote: try row.decode(String.self, forColumn: "quote"),
            createdAt: date(try row.decode(Double.self, forColumn: "created_at")))
    }

    nonisolated static func uuid(_ row: Row, _ column: String) throws -> UUID {
        let raw = try row.decode(String.self, forColumn: column)
        guard let value = UUID(uuidString: raw) else {
            throw MemoryError.unavailable("invalid UUID in \(column)")
        }
        return value
    }

    nonisolated static func optionalUUID(_ row: Row, _ column: String) throws -> UUID? {
        guard let raw = try row.decode(String?.self, forColumn: column) else { return nil }
        return UUID(uuidString: raw)
    }

    nonisolated static func tags(_ raw: String) -> [String] {
        guard let data = raw.data(using: .utf8),
            let values = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return values
    }

    nonisolated private static func date(_ interval: Double) -> Date {
        Date(timeIntervalSince1970: interval)
    }

    nonisolated private static func optionalDate(_ row: Row, _ column: String) -> Date? {
        guard let value = try? row.decode(Double?.self, forColumn: column) else {
            return nil
        }
        return date(value)
    }
}

extension MemoryItem {
    nonisolated var arguments: [any DatabaseValueConvertible?] {
        [
            id.uuidString, kind.rawValue, text, normalizedText, subject, predicate, object,
            (try? JSONEncoder().encode(tags)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]",
            projectID, conversationID?.uuidString, importance, confidence, status.rawValue,
            userPinned ? 1 : 0, needsReview ? 1 : 0, createdAt.timeIntervalSince1970,
            updatedAt.timeIntervalSince1970, lastAccessedAt?.timeIntervalSince1970,
            expiresAt?.timeIntervalSince1970, supersededBy?.uuidString, extractionVersion,
            structuredKey,
        ]
    }
}
