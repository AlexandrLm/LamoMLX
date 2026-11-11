import Foundation
import GRDB

/// Owns the SQLite queue for `memory.sqlite`. Corrupt or superseded files are
/// moved aside instead of deleted, mirroring `ChatHistoryStore`'s quarantine.
nonisolated final class MemoryDatabase: Sendable {
    let queue: DatabaseQueue
    let directory: URL
    let fileURL: URL

    convenience init(inMemory: Bool) throws {
        if inMemory {
            let queue = try DatabaseQueue()
            try MemoryMigrations.migrator.migrate(queue)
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

        do {
            let queue = try Self.openQueue(at: fileURL, inMemory: false)
            if FileManager.default.fileExists(atPath: fileURL.path),
                (try? queue.read { try MemoryMigrations.migrator.hasCompletedMigrations($0) })
                    == false
            {
                try? queue.writeWithoutTransaction { db in
                    try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
                }
                Self.backup(fileURL)
            }
            try MemoryMigrations.migrator.migrate(queue)
            self.init(queue: queue, directory: directory, fileURL: fileURL)
        } catch {
            // Never move a healthy but locked/temporarily unavailable file
            // aside. Quarantine only when SQLite says the image is not a DB.
            guard Self.isCorruption(error) else { throw error }
            Self.quarantine(fileURL)
            let queue = try Self.openQueue(at: fileURL, inMemory: false)
            try MemoryMigrations.migrator.migrate(queue)
            self.init(queue: queue, directory: directory, fileURL: fileURL)
        }
    }

    private init(queue: DatabaseQueue, directory: URL, fileURL: URL) {
        self.queue = queue
        self.directory = directory
        self.fileURL = fileURL
    }

    private static func openQueue(at fileURL: URL, inMemory: Bool) throws -> DatabaseQueue {
        var configuration = Configuration()
        configuration.busyMode = .timeout(2)
        if !inMemory {
            configuration.journalMode = .wal
        }
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
        }
        return try DatabaseQueue(path: fileURL.path, configuration: configuration)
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

        return migrator
    }()
}
