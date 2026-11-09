import Foundation
import GRDB

extension MemoryStore {
    // MARK: - Spaces

    /// `modelID`/`dim`/`version` narrow the lookup to one exact space. This is
    /// required after switching models: old active spaces stay readable for
    /// their own vectors but must never serve a query from another model.
    func activeSpace(
        for provider: MemoryEmbeddingProviderID,
        modelID: String? = nil,
        dim: Int? = nil,
        version: Int? = nil
    ) throws -> MemoryEmbeddingSpace? {
        try database.queue.read { db in
            var conditions = ["provider = ?", "status = 'active'"]
            var arguments: [any DatabaseValueConvertible?] = [provider.rawValue]
            if let modelID {
                conditions.append("model_id = ?")
                arguments.append(modelID)
            }
            if let dim {
                conditions.append("dim = ?")
                arguments.append(dim)
            }
            if let version {
                conditions.append("version = ?")
                arguments.append(version)
            }
            let sql = """
                SELECT * FROM memory_embedding_spaces
                WHERE \(conditions.joined(separator: " AND "))
                ORDER BY activated_at DESC, created_at DESC
                LIMIT 1
                """
            guard let row = try Row.fetchOne(
                db, sql: sql, arguments: StatementArguments(arguments))
            else { return nil }
            return try MemoryRow.space(row)
        }
    }

    /// Registers a space in `building`. If the same space already exists, its
    /// counts are refreshed instead of resetting progress.
    @discardableResult
    func beginSpace(
        provider: MemoryEmbeddingProviderID,
        modelID: String,
        dim: Int,
        version: Int = MemoryEmbeddingRecipe.version
    ) throws -> MemoryEmbeddingSpace {
        try database.queue.write { db in
            let now = Date().timeIntervalSince1970
            try db.execute(
                sql: """
                    INSERT OR IGNORE INTO memory_embedding_spaces
                        (provider, model_id, dim, version, status, expected_count,
                         ready_count, created_at)
                    VALUES (?, ?, ?, ?, 'building', 0, 0, ?)
                    """,
                arguments: [provider.rawValue, modelID, dim, version, now])
            try Self.refreshSpaceCounts(db)
            guard let row = try Row.fetchOne(
                db,
                sql: """
                    SELECT * FROM memory_embedding_spaces
                    WHERE provider = ? AND model_id = ? AND dim = ? AND version = ?
                    """,
                arguments: [provider.rawValue, modelID, dim, version])
            else { throw MemoryError.unavailable("space was not created") }
            return try MemoryRow.space(row)
        }
    }

    func storeEmbedding(
        memoryID: UUID,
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
                    sql: "SELECT text FROM memories WHERE id = ?",
                    arguments: [memoryID.uuidString])
            }) else {
                throw MemoryError.unavailable("memory not found while storing embedding")
            }
            resolvedHash = MemoryContentHash.hash(text)
        }
        let now = Date().timeIntervalSince1970
        try database.queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO memory_embeddings
                        (memory_id, provider, model_id, dim, version, vector,
                         created_at, updated_at, content_hash)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(memory_id, provider, model_id, dim, version)
                    DO UPDATE SET vector = excluded.vector,
                                  content_hash = excluded.content_hash,
                                  updated_at = excluded.updated_at
                    """,
                arguments: [
                    memoryID.uuidString, space.provider.rawValue, space.modelID, space.dim,
                    space.version, MemoryVectorCodec.encode(normalized), now, now,
                    resolvedHash,
                ])
            // Counters are refreshed once per batch by the controller. Doing it
            // per vector made an initial 2k-memory index O(n²) COUNT queries.
        }
    }

    /// Recomputes space counters after a batch of embeddings was written.
    func refreshSpaceCounts() throws {
        try database.queue.write { db in
            try Self.refreshSpaceCounts(db)
        }
    }

    func embedding(
        memoryID: UUID, space: MemoryEmbeddingSpace
    ) throws -> [Float]? {
        try database.queue.read { db in
            guard let data = try Data.fetchOne(
                db,
                sql: """
                    SELECT vector FROM memory_embeddings
                    WHERE memory_id = ? AND provider = ? AND model_id = ?
                      AND dim = ? AND version = ?
                    """,
                arguments: [
                    memoryID.uuidString, space.provider.rawValue, space.modelID,
                    space.dim, space.version,
                ])
            else { return nil }
            return MemoryVectorCodec.decode(data, dim: space.dim)
        }
    }

    /// All usable vectors in one space, restricted to active, unexpired
    /// memories. Corrupt rows are skipped so one bad BLOB cannot break search.
    func activeEmbeddings(
        space: MemoryEmbeddingSpace, now: Date = Date()
    ) throws -> [UUID: [Float]] {
        try database.queue.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT m.id AS memory_id, e.vector AS vector
                    FROM memories m
                    JOIN memory_embeddings e ON e.memory_id = m.id
                    WHERE m.status = 'active'
                      AND (m.expires_at IS NULL OR m.expires_at > ?)
                      AND e.provider = ? AND e.model_id = ? AND e.dim = ? AND e.version = ?
                      AND (e.content_hash = '' OR e.content_hash = m.content_hash)
                    """,
                arguments: [
                    now.timeIntervalSince1970, space.provider.rawValue, space.modelID,
                    space.dim, space.version,
                ])
            var result: [UUID: [Float]] = [:]
            result.reserveCapacity(rows.count)
            for row in rows {
                guard let rawID = try row.decode(String?.self, forColumn: "memory_id"),
                    let id = UUID(uuidString: rawID),
                    let data = try row.decode(Data?.self, forColumn: "vector"),
                    let vector = MemoryVectorCodec.decode(data, dim: space.dim)
                else { continue }
                result[id] = vector
            }
            return result
        }
    }

    func missingActiveMemoryIDs(space: MemoryEmbeddingSpace) throws -> [UUID] {
        try database.queue.read { db in
            let rows = try String.fetchAll(
                db,
                sql: """
                    SELECT m.id FROM memories m
                    WHERE m.status = 'active'
                      AND (m.expires_at IS NULL OR m.expires_at > ?)
                      AND NOT EXISTS (
                          SELECT 1 FROM memory_embeddings e
                          WHERE e.memory_id = m.id
                            AND e.provider = ? AND e.model_id = ? AND e.dim = ? AND e.version = ?
                            AND (e.content_hash = '' OR e.content_hash = m.content_hash)
                      )
                    """,
                arguments: [
                    Date().timeIntervalSince1970, space.provider.rawValue,
                    space.modelID, space.dim, space.version,
                ])
            return rows.compactMap(UUID.init(uuidString:))
        }
    }

    /// Switches the provider's active space only when every active memory has a
    /// vector in the new space. Old vectors remain untouched until this call.
    @discardableResult
    func activateSpace(
        _ space: MemoryEmbeddingSpace, requireComplete: Bool = true
    ) throws -> Bool {
        try database.queue.write { db in
            let now = Date().timeIntervalSince1970
            let activeCount = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM memories
                    WHERE status = 'active'
                      AND (expires_at IS NULL OR expires_at > ?)
                    """,
                arguments: [now]) ?? 0
            let ready = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM memories m
                    JOIN memory_embeddings e ON e.memory_id = m.id
                    WHERE m.status = 'active'
                      AND (m.expires_at IS NULL OR m.expires_at > ?)
                      AND e.provider = ? AND e.model_id = ? AND e.dim = ? AND e.version = ?
                      AND (e.content_hash = '' OR e.content_hash = m.content_hash)
                    """,
                arguments: [
                    now, space.provider.rawValue, space.modelID, space.dim, space.version,
                ]) ?? 0
            let expected = requireComplete ? activeCount : ready
            guard ready >= expected else {
                throw MemoryError.invalidEmbedding(
                    "space is incomplete: \(ready)/\(expected) active memories indexed")
            }
            try db.execute(
                sql: """
                    UPDATE memory_embedding_spaces
                    SET expected_count = ?, ready_count = ?
                    WHERE provider = ? AND model_id = ? AND dim = ? AND version = ?
                    """,
                arguments: [
                    expected, ready, space.provider.rawValue, space.modelID, space.dim,
                    space.version,
                ])
            // Gemma has one active space per provider. NaturalLanguage keeps
            // one active space per script model, so a new Latin space must not
            // retire the Cyrillic one.
            if space.provider == .naturalLanguage {
                try db.execute(
                    sql: """
                        UPDATE memory_embedding_spaces SET status = 'retired'
                        WHERE provider = ? AND status = 'active' AND model_id = ?
                          AND NOT (dim = ? AND version = ?)
                        """,
                    arguments: [
                        space.provider.rawValue, space.modelID, space.dim,
                        space.version,
                    ])
            } else {
                try db.execute(
                    sql: """
                        UPDATE memory_embedding_spaces SET status = 'retired'
                        WHERE provider = ? AND status = 'active'
                          AND NOT (model_id = ? AND dim = ? AND version = ?)
                        """,
                    arguments: [
                        space.provider.rawValue, space.modelID, space.dim,
                        space.version,
                    ])
            }
            try db.execute(
                sql: """
                    UPDATE memory_embedding_spaces
                    SET status = 'active', activated_at = ?,
                        expected_count = ?, ready_count = ?
                    WHERE provider = ? AND model_id = ? AND dim = ? AND version = ?
                    """,
                arguments: [
                    now, expected, ready, space.provider.rawValue, space.modelID, space.dim,
                    space.version,
                ])
            return true
        }
    }

    /// Counts vectors that no longer describe their document. Legacy rows with
    /// an empty hash are treated as current so a migration does not force a
    /// full reindex. A mismatch is repaired by the normal missing-vector pass.
    func staleVectorCount(
        space: MemoryEmbeddingSpace? = nil, now: Date = Date()
    ) throws -> Int {
        try database.queue.read { db in
            var memoryConditions = [
                "m.status = 'active'",
                "(m.expires_at IS NULL OR m.expires_at > ?)",
                "e.content_hash <> ''",
                "e.content_hash <> m.content_hash",
            ]
            var memoryArguments: [any DatabaseValueConvertible?] = [
                now.timeIntervalSince1970
            ]
            var chunkConditions = [
                "e.content_hash <> ''",
                "e.content_hash <> c.content_hash",
            ]
            var chunkArguments: [any DatabaseValueConvertible?] = []
            if let space {
                let fragment = "e.provider = ? AND e.model_id = ? AND e.dim = ? AND e.version = ?"
                memoryConditions.append(fragment)
                memoryArguments.append(space.provider.rawValue)
                memoryArguments.append(space.modelID)
                memoryArguments.append(space.dim)
                memoryArguments.append(space.version)
                chunkConditions.append(fragment)
                chunkArguments.append(space.provider.rawValue)
                chunkArguments.append(space.modelID)
                chunkArguments.append(space.dim)
                chunkArguments.append(space.version)
            }

            let memoryCount = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM memories m
                    JOIN memory_embeddings e ON e.memory_id = m.id
                    WHERE \(memoryConditions.joined(separator: " AND "))
                    """,
                arguments: StatementArguments(memoryArguments)) ?? 0
            let chunkCount = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM conversation_chunks c
                    JOIN chunk_embeddings e ON e.chunk_id = c.id
                    WHERE \(chunkConditions.joined(separator: " AND "))
                    """,
                arguments: StatementArguments(chunkArguments)) ?? 0
            return memoryCount + chunkCount
        }
    }

    func deleteEmbeddings(memoryID: UUID) throws {
        try database.queue.write { db in
            try db.execute(
                sql: "DELETE FROM memory_embeddings WHERE memory_id = ?",
                arguments: [memoryID.uuidString])
            try Self.refreshSpaceCounts(db)
        }
    }

    func deleteEmbeddings(provider: MemoryEmbeddingProviderID) throws {
        try database.queue.write { db in
            try db.execute(
                sql: "DELETE FROM memory_embeddings WHERE provider = ?",
                arguments: [provider.rawValue])
            try db.execute(
                sql: "DELETE FROM chunk_embeddings WHERE provider = ?",
                arguments: [provider.rawValue])
            try db.execute(
                sql: "DELETE FROM memory_embedding_spaces WHERE provider = ?",
                arguments: [provider.rawValue])
        }
    }

    /// Recomputes expected/ready counters from the authoritative rows. Called
    /// inside every write transaction that can change active-memory membership.
    nonisolated static func refreshSpaceCounts(_ db: Database) throws {
        let now = Date().timeIntervalSince1970
        let activeCount = try Int.fetchOne(
            db,
            sql: """
                SELECT COUNT(*) FROM memories
                WHERE status = 'active'
                  AND (expires_at IS NULL OR expires_at > ?)
                """,
            arguments: [now]) ?? 0
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT provider, model_id, dim, version FROM memory_embedding_spaces
                WHERE status IN ('building', 'active')
                """)
        for row in rows {
            let provider = try row.decode(String.self, forColumn: "provider")
            let modelID = try row.decode(String.self, forColumn: "model_id")
            let dim = try row.decode(Int.self, forColumn: "dim")
            let version = try row.decode(Int.self, forColumn: "version")
            let ready = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM memories m
                    JOIN memory_embeddings e ON e.memory_id = m.id
                    WHERE m.status = 'active'
                      AND (m.expires_at IS NULL OR m.expires_at > ?)
                      AND e.provider = ? AND e.model_id = ? AND e.dim = ? AND e.version = ?
                      AND (e.content_hash = '' OR e.content_hash = m.content_hash)
                    """,
                arguments: [now, provider, modelID, dim, version]) ?? 0
            // Language-specific spaces cover only the memories in that
            // language; expecting every active memory would make them
            // permanently incomplete.
            let expected =
                provider == MemoryEmbeddingProviderID.naturalLanguage.rawValue
                ? ready : activeCount
            try db.execute(
                sql: """
                    UPDATE memory_embedding_spaces
                    SET expected_count = ?, ready_count = ?
                    WHERE provider = ? AND model_id = ? AND dim = ? AND version = ?
                    """,
                arguments: [expected, ready, provider, modelID, dim, version])
        }
    }
}

extension MemoryRow {
    nonisolated static func space(_ row: Row) throws -> MemoryEmbeddingSpace {
        MemoryEmbeddingSpace(
            provider: MemoryEmbeddingProviderID(
                rawValue: try row.decode(String.self, forColumn: "provider")) ?? .embeddingGemma,
            modelID: try row.decode(String.self, forColumn: "model_id"),
            dim: try row.decode(Int.self, forColumn: "dim"),
            version: try row.decode(Int.self, forColumn: "version"),
            status: MemorySpaceStatus(
                rawValue: try row.decode(String.self, forColumn: "status")) ?? .building,
            expectedCount: try row.decode(Int.self, forColumn: "expected_count"),
            readyCount: try row.decode(Int.self, forColumn: "ready_count"),
            createdAt: Date(
                timeIntervalSince1970: try row.decode(
                    Double.self, forColumn: "created_at")),
            activatedAt: (try row.decode(Double?.self, forColumn: "activated_at")).map {
                Date(timeIntervalSince1970: $0)
            })
    }
}
