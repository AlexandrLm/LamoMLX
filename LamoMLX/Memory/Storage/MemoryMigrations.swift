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

        return migrator
    }()
}
