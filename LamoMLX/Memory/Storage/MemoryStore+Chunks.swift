import Foundation
import GRDB

extension MemoryStore {
    // MARK: - Writes

    /// Inserts a chunk once per `(conversation, message set)`. Returns false for
    /// a replay of the same turn, which makes live indexing and backfill
    /// idempotent.
    @discardableResult
    func insertChunk(_ chunk: ConversationChunk) throws -> Bool {
        try !insertChunks([chunk]).isEmpty
    }

    @discardableResult
    func insertChunks(_ chunks: [ConversationChunk]) throws -> [UUID] {
        guard !chunks.isEmpty else { return [] }
        return try database.queue.write { db in
            var inserted: [UUID] = []
            for chunk in chunks {
                let messageIDs = try JSONEncoder().encode(chunk.messageIDs)
                guard let messageJSON = String(data: messageIDs, encoding: .utf8) else {
                    continue
                }
                try db.execute(
                    sql: """
                        INSERT OR IGNORE INTO conversation_chunks
                            (id, conversation_id, message_ids, text, user_text,
                             assistant_text, normalized_text, created_at,
                             content_hash, seq)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """,
                    arguments: [
                        chunk.id.uuidString, chunk.conversationID.uuidString, messageJSON,
                        chunk.text, chunk.userText, chunk.assistantText,
                        chunk.normalizedText,
                        chunk.createdAt.timeIntervalSince1970,
                        MemoryContentHash.hash(chunk.text), chunk.seq,
                    ])
                guard db.changesCount > 0 else { continue }
                inserted.append(chunk.id)
                try MemoryFTSMirror.insertChunk(db, chunk: chunk)
            }
            if !inserted.isEmpty {
                _ = try Self.pruneChunks(
                    db,
                    perConversation: ConversationChunkBuilder.maxChunksPerConversation,
                    totalLimit: ConversationChunkBuilder.maxChunksTotal)
            }
            return inserted
        }
    }

    /// Keeps the newest `limit` chunks per conversation and removes older ones
    /// from the standalone FTS mirror as well. Chunk embeddings disappear via
    /// the foreign-key cascade.
    @discardableResult
    func pruneChunks(
        perConversation limit: Int = ConversationChunkBuilder.maxChunksPerConversation,
        totalLimit: Int = ConversationChunkBuilder.maxChunksTotal
    ) throws -> Int {
        guard limit > 0, totalLimit > 0 else { return 0 }
        return try database.queue.write { db in
            try Self.pruneChunks(
                db, perConversation: limit, totalLimit: totalLimit)
        }
    }

    nonisolated static func pruneChunks(
        _ db: Database,
        perConversation limit: Int,
        totalLimit: Int = ConversationChunkBuilder.maxChunksTotal
    ) throws -> Int {
        guard limit > 0, totalLimit > 0 else { return 0 }

        var ids = Set(
            try String.fetchAll(
                db,
                sql: """
                    SELECT id FROM (
                        SELECT id,
                               ROW_NUMBER() OVER (
                                   PARTITION BY conversation_id
                                   ORDER BY seq DESC, created_at DESC, id DESC
                               ) AS position
                        FROM conversation_chunks
                    ) WHERE position > ?
                    """,
                arguments: [limit]))
        ids.formUnion(
            try String.fetchAll(
                db,
                sql: """
                    SELECT id FROM conversation_chunks
                    ORDER BY created_at DESC, seq DESC, id DESC
                    LIMIT -1 OFFSET ?
                    """,
                arguments: [totalLimit]))
        guard !ids.isEmpty else { return 0 }

        // Deleting in batches stays below SQLite's bound-variable limit when
        // the global cap removes thousands of rows at once.
        let all = Array(ids)
        var start = 0
        while start < all.count {
            let end = min(start + 500, all.count)
            let batch = Array(all[start..<end])
            let placeholders = Array(repeating: "?", count: batch.count)
                .joined(separator: ",")
            let arguments = StatementArguments(batch)
            try MemoryFTSMirror.deleteChunks(db, ids: batch)
            try db.execute(
                sql: "DELETE FROM conversation_chunks WHERE id IN (\(placeholders))",
                arguments: arguments)
            start = end
        }
        return all.count
    }

    func deleteChunks(conversationID: UUID) throws {
        try database.queue.write { db in
            try MemoryFTSMirror.deleteChunks(db, conversationID: conversationID)
            try db.execute(
                sql: "DELETE FROM conversation_chunks WHERE conversation_id = ?",
                arguments: [conversationID.uuidString])
            try db.execute(
                sql: "DELETE FROM conversation_index_state WHERE conversation_id = ?",
                arguments: [conversationID.uuidString])
        }
    }

    /// A retry replaces one assistant message; remove the chunk that contained
    /// it so a stale answer is not retrievable. Message keys are stable
    /// `index-N` positions, not UUIDs, because old history has no IDs.
    func deleteChunks(conversationID: UUID, containingMessageIndex index: Int) throws {
        let pattern = "%\"index-\(index)\"%"
        try database.queue.write { db in
            try MemoryFTSMirror.deleteChunks(
                db, conversationID: conversationID, containingMessageIndex: index)
            try db.execute(
                sql: """
                    DELETE FROM conversation_chunks
                    WHERE conversation_id = ? AND message_ids LIKE ?
                    """,
                arguments: [conversationID.uuidString, pattern])
        }
    }

    // MARK: - Index state

    func indexState(conversationID: UUID) throws -> Int {
        try database.queue.read { db in
            try Int.fetchOne(
                db,
                sql: """
                    SELECT processed_count FROM conversation_index_state
                    WHERE conversation_id = ?
                    """,
                arguments: [conversationID.uuidString]) ?? 0
        }
    }

    func setIndexState(conversationID: UUID, processedCount: Int) throws {
        try database.queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO conversation_index_state
                        (conversation_id, processed_count, updated_at)
                    VALUES (?, ?, ?)
                    ON CONFLICT(conversation_id)
                    DO UPDATE SET processed_count = excluded.processed_count,
                                  updated_at = excluded.updated_at
                    """,
                arguments: [
                    conversationID.uuidString, max(0, processedCount),
                    Date().timeIntervalSince1970,
                ])
        }
    }

    // MARK: - Reads

    func chunk(id: UUID) throws -> ConversationChunk? {
        try database.queue.read { db in
            guard let row = try Row.fetchOne(
                db, sql: "SELECT * FROM conversation_chunks WHERE id = ?",
                arguments: [id.uuidString])
            else { return nil }
            return try MemoryRow.chunk(row)
        }
    }

    func chunks(ids: [UUID]) throws -> [ConversationChunk] {
        guard !ids.isEmpty else { return [] }
        return try database.queue.read { db in
            var chunks: [ConversationChunk] = []
            chunks.reserveCapacity(ids.count)
            for start in stride(from: 0, to: ids.count, by: 500) {
                let end = min(start + 500, ids.count)
                let batch = ids[start..<end].map(\.uuidString)
                let placeholders = Array(repeating: "?", count: batch.count)
                    .joined(separator: ",")
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT * FROM conversation_chunks WHERE id IN (\(placeholders))",
                    arguments: StatementArguments(batch))
                chunks.append(contentsOf: try rows.map(MemoryRow.chunk))
            }
            return chunks
        }
    }

    func chunks(
        excluding conversationID: UUID? = nil,
        limit: Int = 5_000
    ) throws -> [ConversationChunk] {
        try database.queue.read { db in
            let sql: String
            let arguments: [any DatabaseValueConvertible?]
            if let conversationID {
                sql = """
                    SELECT * FROM conversation_chunks
                    WHERE conversation_id <> ?
                    ORDER BY created_at DESC
                    LIMIT ?
                    """
                arguments = [conversationID.uuidString, limit]
            } else {
                sql = """
                    SELECT * FROM conversation_chunks
                    ORDER BY created_at DESC
                    LIMIT ?
                    """
                arguments = [limit]
            }
            let rows = try Row.fetchAll(
                db, sql: sql, arguments: StatementArguments(arguments))
            return try rows.map(MemoryRow.chunk)
        }
    }

    func searchChunksFTS(
        _ query: String,
        limit: Int = 200,
        useFTS2: Bool? = nil
    ) throws -> [ChunkSearchHit] {
        try searchChunksFTS(
            matches: MemoryFTS.matchQueries(for: query), limit: limit,
            useFTS2: useFTS2 ?? MemoryFeatureFlags.current.ftsV2Read).hits
    }

    func searchChunksFTS(
        matches: (strict: String, relaxed: String),
        limit: Int,
        useFTS2: Bool
    ) throws -> (hits: [ChunkSearchHit], usedRelaxed: Bool) {
        guard limit > 0, !matches.strict.isEmpty else { return ([], false) }
        let table = useFTS2 ? "chunks_fts2" : "chunks_fts"
        // The user's own words weigh three times the assistant's answer.
        let bm25 =
            useFTS2
            ? "bm25(chunks_fts2, 0.0, 3.0, 1.0)"
            : "bm25(chunks_fts, 0.0, 1.0, 1.0)"
        return try database.queue.read { db in
            try MemoryFTS.search(matches, limit: limit, id: \.chunk.id) { match in
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT c.*, \(bm25) AS bm25_score
                        FROM \(table)
                        JOIN conversation_chunks c ON c.id = \(table).chunk_id
                        WHERE \(table) MATCH ?
                        ORDER BY bm25_score, c.id
                        LIMIT ?
                        """,
                    arguments: [match, limit])
                return try rows.map { row in
                    ChunkSearchHit(
                        chunk: try MemoryRow.chunk(row),
                        rawBM25: (try? row.decode(Double.self, forColumn: "bm25_score")) ?? 0)
                }
            }
        }
    }

    func chunkCount() throws -> Int {
        try database.queue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM conversation_chunks") ?? 0
        }
    }

    // MARK: - Chunk embeddings

    func storeChunkEmbedding(
        chunkID: UUID,
        space: MemoryEmbeddingSpace,
        vector: [Float],
        contentHash: String? = nil
    ) throws {
        guard vector.count == space.dim else {
            throw MemoryError.invalidEmbedding(
                "expected \(space.dim) values, got \(vector.count)")
        }
        guard let normalized = MemoryVectorCodec.normalized(vector) else {
            throw MemoryError.invalidEmbedding("vector contains no finite direction")
        }
        let resolvedHash: String
        if let contentHash {
            resolvedHash = contentHash
        } else {
            guard let text = try database.queue.read({ db in
                try String.fetchOne(
                    db,
                    sql: "SELECT text FROM conversation_chunks WHERE id = ?",
                    arguments: [chunkID.uuidString])
            }) else {
                throw MemoryError.unavailable("chunk not found while storing embedding")
            }
            resolvedHash = MemoryContentHash.hash(text)
        }
        let now = Date().timeIntervalSince1970
        try database.queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO chunk_embeddings
                        (chunk_id, provider, model_id, dim, version, vector,
                         created_at, updated_at, content_hash)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(chunk_id, provider, model_id, dim, version)
                    DO UPDATE SET vector = excluded.vector,
                                  content_hash = excluded.content_hash,
                                  updated_at = excluded.updated_at
                    """,
                arguments: [
                    chunkID.uuidString, space.provider.rawValue, space.modelID, space.dim,
                    space.version, MemoryVectorCodec.encode(normalized), now, now,
                    resolvedHash,
                ])
        }
    }

    func activeChunkEmbeddings(
        space: MemoryEmbeddingSpace, limit: Int = 5_000
    ) throws -> [UUID: [Float]] {
        try database.queue.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT c.id AS chunk_id, e.vector AS vector
                    FROM conversation_chunks c
                    JOIN chunk_embeddings e ON e.chunk_id = c.id
                    WHERE e.provider = ? AND e.model_id = ? AND e.dim = ? AND e.version = ?
                      AND (e.content_hash = '' OR e.content_hash = c.content_hash)
                    ORDER BY c.created_at DESC, c.seq DESC, c.id DESC
                    LIMIT ?
                    """,
                arguments: [
                    space.provider.rawValue, space.modelID, space.dim, space.version, limit,
                ])
            var result: [UUID: [Float]] = [:]
            result.reserveCapacity(rows.count)
            for row in rows {
                guard let rawID = try row.decode(String?.self, forColumn: "chunk_id"),
                    let id = UUID(uuidString: rawID),
                    let data = try row.decode(Data?.self, forColumn: "vector"),
                    let vector = MemoryVectorCodec.decode(data, dim: space.dim)
                else { continue }
                result[id] = vector
            }
            return result
        }
    }

    func missingChunkIDs(space: MemoryEmbeddingSpace, limit: Int = 5_000) throws -> [UUID] {
        try database.queue.read { db in
            let rows = try String.fetchAll(
                db,
                sql: """
                    SELECT c.id FROM conversation_chunks c
                    WHERE NOT EXISTS (
                        SELECT 1 FROM chunk_embeddings e
                        WHERE e.chunk_id = c.id
                          AND e.provider = ? AND e.model_id = ? AND e.dim = ? AND e.version = ?
                          AND (e.content_hash = '' OR e.content_hash = c.content_hash)
                    )
                    ORDER BY c.created_at DESC
                    LIMIT ?
                    """,
                arguments: [
                    space.provider.rawValue, space.modelID, space.dim, space.version, limit,
                ])
            return rows.compactMap(UUID.init(uuidString:))
        }
    }
}

extension MemoryRow {
    nonisolated static func chunk(_ row: Row) throws -> ConversationChunk {
        let rawIDs = try row.decode(String.self, forColumn: "message_ids")
        let messageIDs =
            (try? JSONDecoder().decode([String].self, from: Data(rawIDs.utf8))) ?? []
        return ConversationChunk(
            id: try uuid(row, "id"),
            conversationID: try uuid(row, "conversation_id"),
            messageIDs: messageIDs,
            text: try row.decode(String.self, forColumn: "text"),
            userText: try row.decode(String.self, forColumn: "user_text"),
            assistantText: try row.decode(String.self, forColumn: "assistant_text"),
            normalizedText: try row.decode(String.self, forColumn: "normalized_text"),
            createdAt: Date(
                timeIntervalSince1970: try row.decode(
                    Double.self, forColumn: "created_at")),
            seq: try row.decode(Int.self, forColumn: "seq"))
    }
}
