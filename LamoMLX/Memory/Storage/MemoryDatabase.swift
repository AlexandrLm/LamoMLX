import Foundation
import GRDB
import os

/// Owns the SQLite queue for `memory.sqlite`. Corrupt or superseded files are
/// moved aside instead of deleted, mirroring `ChatHistoryStore`'s quarantine.
nonisolated final class MemoryDatabase: Sendable {
    let queue: DatabaseQueue
    let directory: URL
    let fileURL: URL

    convenience init(inMemory: Bool) throws {
        if inMemory {
            let queue = try DatabaseQueue(
                named: nil, configuration: Self.makeConfiguration(inMemory: true))
            try MemoryMigrations.migrator.migrate(queue)
            try MemoryMigrations.rebuildFTS2IfNeeded(queue)
            self.init(queue: queue, directory: FileManager.default.temporaryDirectory,
                      fileURL: URL(fileURLWithPath: ":memory:"))
        } else {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "LamoMLXMemory-\(UUID().uuidString)", isDirectory: true)
            try self.init(directory: directory)
        }
    }

    convenience init(directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("memory.sqlite")
        let alreadyExists = FileManager.default.fileExists(atPath: fileURL.path)

        do {
            let queue = try Self.openQueue(at: fileURL, inMemory: false)
            if alreadyExists,
                (try? queue.read { try MemoryMigrations.migrator.hasCompletedMigrations($0) })
                    == false
            {
                try? queue.writeWithoutTransaction { db in
                    try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
                }
                Self.backup(fileURL)
            }
            try MemoryMigrations.migrator.migrate(queue)
            try MemoryMigrations.rebuildFTS2IfNeeded(queue)
            self.init(queue: queue, directory: directory, fileURL: fileURL)
            configureFileProtection()
        } catch {
            // Never move a healthy but locked/temporarily unavailable file
            // aside. Quarantine only when SQLite says the image is not a DB.
            guard Self.isCorruption(error) else { throw error }
            Self.quarantine(fileURL)
            let queue = try Self.openQueue(at: fileURL, inMemory: false)
            try MemoryMigrations.migrator.migrate(queue)
            try MemoryMigrations.rebuildFTS2IfNeeded(queue)
            self.init(queue: queue, directory: directory, fileURL: fileURL)
            configureFileProtection()
        }
    }

    private init(queue: DatabaseQueue, directory: URL, fileURL: URL) {
        self.queue = queue
        self.directory = directory
        self.fileURL = fileURL
    }

    /// `memory.sqlite` holds remembered personal facts, so it stays out of
    /// iCloud/iTunes backups. On iOS the file also gets an explicit protection
    /// class; on this platform the default is already the same class, so the
    /// call is only a guarantee, not a new protection. Errors are logged and
    /// never fail the open: a chat without memory is acceptable, a database
    /// that refuses to open is not.
    private func configureFileProtection() {
        for suffix in ["", "-wal", "-shm", ".bak"] {
            Self.protectFile(URL(fileURLWithPath: fileURL.path + suffix))
        }
    }

    private static func protectFile(_ file: URL) {
        let manager = FileManager.default
        guard manager.fileExists(atPath: file.path) else { return }
        var url = file
        do {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            AppLog.memory.error("backup exclusion failed: \(error, privacy: .public)")
        }
        #if os(iOS)
            do {
                try manager.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                    ofItemAtPath: file.path)
            } catch {
                AppLog.memory.error("file protection failed: \(error, privacy: .public)")
            }
        #endif
    }

    private static func makeConfiguration(inMemory: Bool) -> Configuration {
        var configuration = Configuration()
        configuration.busyMode = .timeout(2)
        if !inMemory {
            configuration.journalMode = .wal
        }
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
            // Must be registered before any FTS statement references it.
            db.add(tokenizer: LamoTokenizer.self)
        }
        return configuration
    }

    private static func openQueue(at fileURL: URL, inMemory: Bool) throws -> DatabaseQueue {
        try DatabaseQueue(
            path: fileURL.path, configuration: makeConfiguration(inMemory: inMemory))
    }

    /// A small file plus its WAL can be copied cheaply; the copy is only made
    /// when the schema is about to change.
    private static func isCorruption(_ error: Error) -> Bool {
        guard let databaseError = error as? DatabaseError else { return false }
        return databaseError.resultCode == .SQLITE_CORRUPT
            || databaseError.resultCode == .SQLITE_NOTADB
            || databaseError.resultCode == .SQLITE_CORRUPT_VTAB
    }

    private static func backup(_ fileURL: URL) {
        let manager = FileManager.default
        let backup = fileURL.appendingPathExtension("bak")
        try? manager.removeItem(at: backup)
        try? manager.copyItem(at: fileURL, to: backup)
        protectFile(backup)
    }

    private static func quarantine(_ fileURL: URL) {
        let manager = FileManager.default
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let suffix = UUID().uuidString.prefix(8)
        let base = fileURL.deletingPathExtension().lastPathComponent
        let destination = fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(base).corrupt-\(stamp)-\(suffix).sqlite")
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: fileURL.path + suffix)
            guard manager.fileExists(atPath: source.path) else { continue }
            let target = URL(fileURLWithPath: destination.path + suffix)
            try? manager.moveItem(at: source, to: target)
            protectFile(target)
        }
    }

    var fileSize: Int64 {
        let manager = FileManager.default
        var total: Int64 = 0
        for suffix in ["", "-wal", "-shm"] {
            let url = URL(fileURLWithPath: fileURL.path + suffix)
            if let size = (try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    func vacuum() {
        // VACUUM cannot run inside a transaction.
        try? queue.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM")
        }
    }
}
import Foundation
import GRDB

/// Versioned schema for the memory database. Migrations are additive; the
/// only destructive operation is a tested rewrite of a derived index.
nonisolated enum MemoryMigrations {
    static let migrator: DatabaseMigrator = {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS meta (
                    key   TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );

                CREATE TABLE IF NOT EXISTS memories (
                    id                  TEXT PRIMARY KEY,
                    kind                TEXT NOT NULL CHECK (kind IN ('semantic', 'episodic')),
                    text                TEXT NOT NULL,
                    normalized_text     TEXT NOT NULL,
                    subject             TEXT,
                    predicate           TEXT,
                    object              TEXT,
                    tags                TEXT NOT NULL DEFAULT '[]',
                    project_id          TEXT,
                    conversation_id     TEXT,
                    importance          REAL NOT NULL DEFAULT 0.5,
                    confidence          REAL NOT NULL DEFAULT 0.6,
                    status              TEXT NOT NULL DEFAULT 'active'
                                            CHECK (status IN ('active', 'superseded', 'archived')),
                    user_pinned         INTEGER NOT NULL DEFAULT 0,
                    needs_review        INTEGER NOT NULL DEFAULT 0,
                    created_at          REAL NOT NULL,
                    updated_at          REAL NOT NULL,
                    last_accessed_at    REAL,
                    expires_at          REAL,
                    superseded_by       TEXT,
                    extraction_version  INTEGER NOT NULL DEFAULT 1
                );

                CREATE INDEX IF NOT EXISTS idx_memories_status_kind
                    ON memories(status, kind);
                CREATE INDEX IF NOT EXISTS idx_memories_updated
                    ON memories(updated_at DESC);
                CREATE INDEX IF NOT EXISTS idx_memories_project
                    ON memories(project_id);
                CREATE INDEX IF NOT EXISTS idx_memories_conversation
                    ON memories(conversation_id);
                CREATE INDEX IF NOT EXISTS idx_memories_pinned
                    ON memories(user_pinned, status);

                CREATE TABLE IF NOT EXISTS memory_embedding_spaces (
                    provider       TEXT NOT NULL,
                    model_id       TEXT NOT NULL,
                    dim            INTEGER NOT NULL,
                    version        INTEGER NOT NULL,
                    status         TEXT NOT NULL DEFAULT 'building'
                                       CHECK (status IN ('building', 'active', 'retired', 'failed')),
                    expected_count INTEGER NOT NULL DEFAULT 0,
                    ready_count    INTEGER NOT NULL DEFAULT 0,
                    created_at     REAL NOT NULL,
                    activated_at   REAL,
                    PRIMARY KEY (provider, model_id, dim, version)
                );

                -- NaturalLanguage vectors are language-specific, so the active
                -- space is unique per provider+model, not per provider alone.
                CREATE UNIQUE INDEX IF NOT EXISTS idx_embedding_active_per_provider
                    ON memory_embedding_spaces(provider, model_id)
                    WHERE status = 'active';

                CREATE TABLE IF NOT EXISTS memory_embeddings (
                    memory_id  TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
                    provider   TEXT NOT NULL CHECK (provider IN ('embedding_gemma', 'natural_language')),
                    model_id   TEXT NOT NULL,
                    dim        INTEGER NOT NULL,
                    version    INTEGER NOT NULL,
                    vector     BLOB NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    PRIMARY KEY (memory_id, provider, model_id, dim, version)
                );

                CREATE INDEX IF NOT EXISTS idx_embeddings_lookup
                    ON memory_embeddings(provider, model_id, dim, version);

                CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(
                    memory_id UNINDEXED,
                    text,
                    normalized_text,
                    tags,
                    tokenize = 'unicode61 remove_diacritics 2',
                    prefix = '2 3'
                );

                CREATE TABLE IF NOT EXISTS memory_sources (
                    id              TEXT PRIMARY KEY,
                    memory_id       TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
                    conversation_id TEXT,
                    message_id      TEXT,
                    quote           TEXT NOT NULL,
                    created_at      REAL NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_sources_memory
                    ON memory_sources(memory_id);
                CREATE INDEX IF NOT EXISTS idx_sources_conversation
                    ON memory_sources(conversation_id);

                CREATE TABLE IF NOT EXISTS memory_jobs (
                    id              TEXT PRIMARY KEY,
                    conversation_id TEXT,
                    kind            TEXT NOT NULL,
                    payload         TEXT NOT NULL,
                    status          TEXT NOT NULL DEFAULT 'pending'
                                        CHECK (status IN ('pending', 'running', 'done', 'failed')),
                    attempts        INTEGER NOT NULL DEFAULT 0,
                    next_attempt_at REAL,
                    created_at      REAL NOT NULL,
                    updated_at      REAL NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_jobs_status
                    ON memory_jobs(status, next_attempt_at);

                PRAGMA user_version = 1;
                """)
        }

        migrator.registerMigration("v2") { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS conversation_chunks (
                    id              TEXT PRIMARY KEY,
                    conversation_id TEXT NOT NULL,
                    message_ids     TEXT NOT NULL,
                    text            TEXT NOT NULL,
                    normalized_text TEXT NOT NULL,
                    created_at      REAL NOT NULL,
                    UNIQUE(conversation_id, message_ids)
                );

                CREATE INDEX IF NOT EXISTS idx_chunks_conversation
                    ON conversation_chunks(conversation_id, created_at);
                CREATE INDEX IF NOT EXISTS idx_chunks_created
                    ON conversation_chunks(created_at DESC);

                CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(
                    chunk_id UNINDEXED,
                    text,
                    normalized_text,
                    tokenize = 'unicode61 remove_diacritics 2',
                    prefix = '2 3'
                );

                CREATE TABLE IF NOT EXISTS chunk_embeddings (
                    chunk_id   TEXT NOT NULL REFERENCES conversation_chunks(id) ON DELETE CASCADE,
                    provider   TEXT NOT NULL CHECK (provider IN ('embedding_gemma', 'natural_language')),
                    model_id   TEXT NOT NULL,
                    dim        INTEGER NOT NULL,
                    version    INTEGER NOT NULL,
                    vector     BLOB NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    PRIMARY KEY (chunk_id, provider, model_id, dim, version)
                );

                CREATE INDEX IF NOT EXISTS idx_chunk_embeddings_lookup
                    ON chunk_embeddings(provider, model_id, dim, version);

                CREATE TABLE IF NOT EXISTS conversation_index_state (
                    conversation_id TEXT PRIMARY KEY,
                    processed_count INTEGER NOT NULL DEFAULT 0,
                    updated_at      REAL NOT NULL
                );

                PRAGMA user_version = 2;
                """)
        }
        migrator.registerMigration("v3") { db in
            try db.execute(
                sql: "ALTER TABLE memories ADD COLUMN structured_key TEXT")
            try db.execute(
                sql: "CREATE INDEX idx_memories_structured_key ON memories(structured_key)")

            // Cyrillic lowercasing is unreliable in SQLite, so normalize the
            // existing rows in Swift and store the result for direct lookup.
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT id, subject, predicate FROM memories
                    WHERE subject IS NOT NULL AND predicate IS NOT NULL
                    """)
            for row in rows {
                guard let id = try row.decode(String?.self, forColumn: "id"),
                    let subject = try row.decode(String?.self, forColumn: "subject"),
                    let predicate = try row.decode(String?.self, forColumn: "predicate")
                else { continue }
                let key = "\(subject.lowercased())|\(predicate.lowercased())"
                try db.execute(
                    sql: "UPDATE memories SET structured_key = ? WHERE id = ?",
                    arguments: [key, id])
            }
            try db.execute(sql: "PRAGMA user_version = 3")
        }

        migrator.registerMigration("v4") { db in
            // Embeddings remember which text produced them. A text edit changes
            // the hash, so retrieval can ignore the old vector until the
            // indexer replaces it.
            try db.execute(
                sql: "ALTER TABLE memories ADD COLUMN content_hash TEXT NOT NULL DEFAULT ''")
            try db.execute(
                sql: "ALTER TABLE conversation_chunks ADD COLUMN content_hash TEXT NOT NULL DEFAULT ''")
            try db.execute(
                sql: "ALTER TABLE memory_embeddings ADD COLUMN content_hash TEXT NOT NULL DEFAULT ''")
            try db.execute(
                sql: "ALTER TABLE chunk_embeddings ADD COLUMN content_hash TEXT NOT NULL DEFAULT ''")
            try db.execute(sql: "PRAGMA user_version = 4")
        }

        migrator.registerMigration("v5") { db in
            // Local, privacy-safe counters: a day key plus numeric aggregates.
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS metrics_daily (
                    day   TEXT NOT NULL,
                    key   TEXT NOT NULL,
                    count INTEGER NOT NULL DEFAULT 0,
                    sum   REAL NOT NULL DEFAULT 0,
                    max   REAL NOT NULL DEFAULT 0,
                    PRIMARY KEY(day, key)
                );

                PRAGMA user_version = 5;
                """)
        }

        migrator.registerMigration("v6") { db in
            // Backfilled chunks of one chat share `created_at`; the position of
            // the first source message is what makes retention deterministic.
            let columns = try String.fetchAll(
                db, sql: "SELECT name FROM pragma_table_info('conversation_chunks')")
            if !columns.contains("seq") {
                try db.execute(
                    sql: """
                        ALTER TABLE conversation_chunks
                        ADD COLUMN seq INTEGER NOT NULL DEFAULT 0
                        """)
                let rows = try Row.fetchAll(
                    db, sql: "SELECT id, message_ids FROM conversation_chunks")
                for row in rows {
                    let id = try row.decode(String.self, forColumn: "id")
                    let raw = try row.decode(String.self, forColumn: "message_ids")
                    let keys =
                        (try? JSONDecoder().decode(
                            [String].self, from: Data(raw.utf8))) ?? []
                    try db.execute(
                        sql: "UPDATE conversation_chunks SET seq = ? WHERE id = ?",
                        arguments: [ConversationChunkBuilder.sequence(of: keys), id])
                }
            }
            try db.execute(
                sql: """
                    CREATE INDEX IF NOT EXISTS idx_chunks_conv_seq
                    ON conversation_chunks(conversation_id, seq);

                    PRAGMA user_version = 6;
                    """)
        }

        migrator.registerMigration("v7_redact_chunks") { db in
            if try redactStoredChunks(db) > 0 {
                try db.execute(sql: "INSERT INTO chunks_fts(chunks_fts) VALUES ('rebuild')")
            }
            try db.execute(sql: "PRAGMA user_version = 7")
        }

        migrator.registerMigration("v8") { db in
            let columns = try String.fetchAll(
                db, sql: "SELECT name FROM pragma_table_info('conversation_chunks')")
            if !columns.contains("user_text") {
                try db.execute(
                    sql: """
                        ALTER TABLE conversation_chunks
                        ADD COLUMN user_text TEXT NOT NULL DEFAULT ''
                        """)
            }
            if !columns.contains("assistant_text") {
                try db.execute(
                    sql: """
                        ALTER TABLE conversation_chunks
                        ADD COLUMN assistant_text TEXT NOT NULL DEFAULT ''
                        """)
            }
            _ = try fillChunkRoleColumns(db)
            try db.execute(sql: "PRAGMA user_version = 8")
        }

        migrator.registerMigration("v9") { db in
            // Stemmed mirrors. The old tables stay readable until the flag is
            // flipped, and the rebuild below fills these from the source rows.
            try db.execute(sql: """
                CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts2 USING fts5(
                    memory_id UNINDEXED,
                    text,
                    tags,
                    tokenize = 'lamo_ru_en',
                    prefix = '3 4'
                );

                CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts2 USING fts5(
                    chunk_id UNINDEXED,
                    user_text,
                    assistant_text,
                    tokenize = 'lamo_ru_en',
                    prefix = '3 4'
                );

                PRAGMA user_version = 9;
                """)
        }

        migrator.registerMigration("v10") { db in
            // A fact the user deleted by hand must not come back through a
            // later extraction of the same chat.
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS tombstone (
                    key        TEXT PRIMARY KEY,
                    created_at REAL NOT NULL
                );

                PRAGMA user_version = 10;
                """)
        }

        return migrator
    }()

    /// Fills the stemmed mirrors after v9 or after a tokenizer revision.
    /// Batches of 500 keep the read burst bounded on a large archive.
    static func rebuildFTS2IfNeeded(_ queue: DatabaseQueue) throws {
        try queue.write { db in
            let revision = try String.fetchOne(
                db, sql: "SELECT value FROM meta WHERE key = 'fts2.rebuilt'")
            guard revision != "2" else { return }

            // The draft rebuild cleared both mirrors and only filled v2.
            // Repair installations that opened the draft schema.
            let repairLegacy = revision == "1"
            if repairLegacy {
                // Retokenize the draft content before deleting rows with the
                // revised tokenizer.
                try db.execute(sql: """
                    INSERT INTO memories_fts2(memories_fts2) VALUES ('rebuild');
                    INSERT INTO chunks_fts2(chunks_fts2) VALUES ('rebuild');
                    """)
                _ = try fillChunkRoleColumns(db)
                try MemoryFTSMirror.deleteAllFacts(db)
                try MemoryFTSMirror.deleteAllChunks(db)
            } else {
                try db.execute(sql: "DELETE FROM memories_fts2")
                try db.execute(sql: "DELETE FROM chunks_fts2")
            }

            var lastID = ""
            while true {
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT id, text, normalized_text, tags FROM memories
                        WHERE id > ? ORDER BY id LIMIT 500
                        """,
                    arguments: [lastID])
                if rows.isEmpty { break }
                for row in rows {
                    lastID = try row.decode(String.self, forColumn: "id")
                    let text = try row.decode(String.self, forColumn: "text")
                    let tags = try MemoryRow.tags(row.decode(String.self, forColumn: "tags"))
                    if repairLegacy {
                        try MemoryFTSMirror.insertFactV1(
                            db, id: lastID, text: text,
                            normalized: row.decode(String.self, forColumn: "normalized_text"),
                            tags: tags)
                    }
                    try MemoryFTSMirror.insertFactV2(db, id: lastID, text: text, tags: tags)
                }
            }

            lastID = ""
            while true {
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT id, text, normalized_text, user_text, assistant_text
                        FROM conversation_chunks
                        WHERE id > ? ORDER BY id LIMIT 500
                        """,
                    arguments: [lastID])
                if rows.isEmpty { break }
                for row in rows {
                    lastID = try row.decode(String.self, forColumn: "id")
                    if repairLegacy {
                        try MemoryFTSMirror.insertChunkV1(
                            db, id: lastID,
                            text: row.decode(String.self, forColumn: "text"),
                            normalized: row.decode(String.self, forColumn: "normalized_text"))
                    }
                    try MemoryFTSMirror.insertChunkV2(
                        db, id: lastID,
                        user: row.decode(String.self, forColumn: "user_text"),
                        assistant: row.decode(String.self, forColumn: "assistant_text"))
                }
            }

            try db.execute(
                sql: """
                    INSERT OR REPLACE INTO meta (key, value)
                    VALUES ('fts2.rebuilt', '2')
                    """)
        }
    }

    /// Backfills the role columns of chunks written before v8 by splitting the
    /// `User:` / `Assistant:` lines. Rows that already have either column are
    /// skipped, which makes a second run a no-op. Unparseable text is kept as
    /// user text so nothing becomes unreachable.
    nonisolated static func fillChunkRoleColumns(_ db: Database) throws -> Int {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT id, text, user_text, assistant_text
                FROM conversation_chunks
                """)
        var changed = 0
        for row in rows {
            let id = try row.decode(String.self, forColumn: "id")
            let user = try row.decode(String.self, forColumn: "user_text")
            let assistant = try row.decode(String.self, forColumn: "assistant_text")
            guard user.isEmpty, assistant.isEmpty else { continue }
            let text = try row.decode(String.self, forColumn: "text")
            let parts = ConversationChunkBuilder.parts(of: text)
            let resolvedAssistant = String(
                parts.assistant.prefix(ConversationChunkBuilder.maxAssistantCharacters))
            guard !parts.user.isEmpty || !resolvedAssistant.isEmpty else {
                continue
            }
            try db.execute(
                sql: """
                    UPDATE conversation_chunks
                    SET user_text = ?, assistant_text = ?
                    WHERE id = ?
                    """,
                arguments: [parts.user, resolvedAssistant, id])
            changed += 1
        }
        return changed
    }

    /// Rewrites already stored chunks through `MemoryRedactor`. Vectors are
    /// dropped because they described the old text; the indexer rebuilds only
    /// those rows. Running it twice changes nothing.
    nonisolated static func redactStoredChunks(_ db: Database) throws -> Int {
        let rows = try Row.fetchAll(
            db, sql: "SELECT id, text FROM conversation_chunks")
        var changed = 0
        for row in rows {
            let id = try row.decode(String.self, forColumn: "id")
            let text = try row.decode(String.self, forColumn: "text")
            let redacted = MemoryRedactor.redact(text)
            guard redacted.wasRedacted else { continue }
            let normalized = MemoryTextNormalizer.normalize(redacted.text)
            let hash = MemoryContentHash.hash(redacted.text)
            try db.execute(
                sql: """
                    UPDATE conversation_chunks
                    SET text = ?, normalized_text = ?, content_hash = ?
                    WHERE id = ?
                    """,
                arguments: [redacted.text, normalized, hash, id])
            try db.execute(
                sql: "DELETE FROM chunks_fts WHERE chunk_id = ?", arguments: [id])
            try MemoryFTSMirror.insertChunkV1(
                db, id: id, text: redacted.text, normalized: normalized)
            try db.execute(
                sql: "DELETE FROM chunk_embeddings WHERE chunk_id = ?",
                arguments: [id])
            changed += 1
        }
        return changed
    }
}
