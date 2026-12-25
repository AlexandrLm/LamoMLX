import Foundation
import GRDB
import os

/// SQLite storage for notebooks: sources, their structure, retrievable chunks
/// with an FTS5 index, embedding vectors, the grounded conversation and notes.
///
/// One `DatabasePool` per process. Writes are serialized by GRDB; reads run
/// concurrently, so retrieval never waits for an indexing batch.
nonisolated final class NotebookDatabase: Sendable {
    let pool: DatabasePool
    let directory: URL

    static let fileName = "notebooks.sqlite"

    /// `Application Support/LamoMLX/Notebooks`. Excluded from backups: the
    /// originals and the index can be large and are rebuilt from the files.
    static func defaultDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true)
        var directory = base
            .appendingPathComponent("LamoMLX", isDirectory: true)
            .appendingPathComponent("Notebooks", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        return directory
    }

    init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { db in
            // Registering a tokenizer ends the process when the file cannot
            // be read. This read fails first, with an error to show.
            _ = try Int.fetchOne(db, sql: "SELECT count(*) FROM sqlite_master")
            db.add(tokenizer: LamoTokenizer.self)
        }
        let path = directory.appendingPathComponent(Self.fileName).path
        pool = try DatabasePool(path: path, configuration: configuration)
        #if os(iOS)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: path)
        #endif
        try Self.migrator.migrate(pool)
    }

    /// For callers that can go on without the result: a failure is logged
    /// with its place instead of disappearing in `try?`.
    @discardableResult
    func attempt<Value>(
        _ body: (NotebookDatabase) throws -> Value?,
        function: StaticString = #function, line: UInt = #line
    ) -> Value? {
        do {
            return try body(self)
        } catch {
            AppLog.notebook.error(
                "\(function, privacy: .public):\(line) \(error, privacy: .public)")
            return nil
        }
    }

    /// Folder with the original files of one notebook.
    func sourcesDirectory(for notebookID: UUID) -> URL {
        directory
            .appendingPathComponent(notebookID.uuidString, isDirectory: true)
            .appendingPathComponent("sources", isDirectory: true)
    }

    func fileURL(for source: NotebookSource) -> URL? {
        guard let fileName = source.fileName else { return nil }
        return sourcesDirectory(for: source.notebookID)
            .appendingPathComponent(fileName)
    }

    // MARK: - Schema

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(
                sql: """
                    CREATE TABLE notebooks (
                        id TEXT PRIMARY KEY,
                        title TEXT NOT NULL,
                        created_at DOUBLE NOT NULL,
                        updated_at DOUBLE NOT NULL,
                        allows_general INTEGER NOT NULL DEFAULT 0
                    );
                    CREATE TABLE sources (
                        id TEXT PRIMARY KEY,
                        notebook_id TEXT NOT NULL REFERENCES notebooks(id) ON DELETE CASCADE,
                        kind TEXT NOT NULL,
                        title TEXT NOT NULL,
                        file_name TEXT,
                        url TEXT,
                        sha256 TEXT NOT NULL,
                        status TEXT NOT NULL,
                        progress DOUBLE NOT NULL DEFAULT 0,
                        pipeline_version INTEGER NOT NULL,
                        language TEXT,
                        page_count INTEGER NOT NULL DEFAULT 0,
                        token_count INTEGER NOT NULL DEFAULT 0,
                        summary TEXT,
                        summary_model_id TEXT,
                        topics_json TEXT NOT NULL DEFAULT '[]',
                        questions_json TEXT NOT NULL DEFAULT '[]',
                        error TEXT,
                        is_selected INTEGER NOT NULL DEFAULT 1,
                        created_at DOUBLE NOT NULL,
                        ocr_mode TEXT NOT NULL DEFAULT 'system'
                    );
                    CREATE INDEX sources_notebook ON sources(notebook_id);
                    CREATE TABLE pages (
                        source_id TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
                        idx INTEGER NOT NULL,
                        width DOUBLE NOT NULL,
                        height DOUBLE NOT NULL,
                        origin TEXT NOT NULL,
                        quality DOUBLE NOT NULL,
                        has_visual INTEGER NOT NULL DEFAULT 0,
                        PRIMARY KEY (source_id, idx)
                    );
                    CREATE TABLE blocks (
                        source_id TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
                        ord INTEGER NOT NULL,
                        kind TEXT NOT NULL,
                        level INTEGER NOT NULL,
                        text TEXT NOT NULL,
                        page INTEGER,
                        box_json TEXT,
                        confidence DOUBLE NOT NULL,
                        PRIMARY KEY (source_id, ord)
                    );
                    CREATE INDEX blocks_page ON blocks(source_id, page);
                    CREATE TABLE sections (
                        source_id TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
                        ord INTEGER NOT NULL,
                        parent_ord INTEGER,
                        title TEXT NOT NULL,
                        level INTEGER NOT NULL,
                        page_from INTEGER,
                        page_to INTEGER,
                        block_from INTEGER NOT NULL,
                        block_to INTEGER NOT NULL,
                        summary TEXT,
                        summary_model_id TEXT,
                        PRIMARY KEY (source_id, ord)
                    );
                    CREATE TABLE chunks (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        source_id TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
                        ord INTEGER NOT NULL,
                        section_ord INTEGER NOT NULL,
                        kind TEXT NOT NULL,
                        text TEXT NOT NULL,
                        heading_path TEXT NOT NULL,
                        page_from INTEGER,
                        page_to INTEGER,
                        block_from INTEGER NOT NULL,
                        block_to INTEGER NOT NULL,
                        tokens INTEGER NOT NULL,
                        boxes_json TEXT NOT NULL DEFAULT '[]'
                    );
                    CREATE INDEX chunks_source ON chunks(source_id, ord);
                    CREATE TABLE spaces (
                        id INTEGER PRIMARY KEY AUTOINCREMENT,
                        provider TEXT NOT NULL,
                        model_id TEXT NOT NULL,
                        dim INTEGER NOT NULL,
                        recipe_version INTEGER NOT NULL,
                        UNIQUE (provider, model_id, dim, recipe_version)
                    );
                    CREATE TABLE vectors (
                        owner_kind TEXT NOT NULL,
                        owner_id TEXT NOT NULL,
                        source_id TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
                        space_id INTEGER NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
                        vector BLOB NOT NULL,
                        PRIMARY KEY (owner_kind, owner_id, space_id)
                    );
                    CREATE INDEX vectors_source ON vectors(source_id, space_id);
                    CREATE TABLE messages (
                        id TEXT PRIMARY KEY,
                        notebook_id TEXT NOT NULL REFERENCES notebooks(id) ON DELETE CASCADE,
                        role TEXT NOT NULL,
                        text TEXT NOT NULL,
                        reasoning TEXT NOT NULL DEFAULT '',
                        citations_json TEXT NOT NULL DEFAULT '[]',
                        mode TEXT,
                        fallback_json TEXT NOT NULL DEFAULT '[]',
                        model_id TEXT,
                        tps DOUBLE,
                        error TEXT,
                        created_at DOUBLE NOT NULL
                    );
                    CREATE INDEX messages_notebook ON messages(notebook_id, created_at);
                    CREATE TABLE notes (
                        id TEXT PRIMARY KEY,
                        notebook_id TEXT NOT NULL REFERENCES notebooks(id) ON DELETE CASCADE,
                        title TEXT NOT NULL,
                        body TEXT NOT NULL,
                        citations_json TEXT NOT NULL DEFAULT '[]',
                        created_at DOUBLE NOT NULL
                    );
                    """)
            try db.execute(
                sql: """
                    CREATE VIRTUAL TABLE chunks_fts USING fts5(
                        text, heading, title,
                        tokenize='\(LamoTokenizer.name)'
                    )
                    """)
        }
        migrator.registerMigration("v2-source-title") { db in
            // A title the user typed; the pipeline must not replace it with
            // the one from the file.
            try db.execute(
                sql: "ALTER TABLE sources ADD COLUMN has_own_title INTEGER NOT NULL DEFAULT 0")
        }
        return migrator
    }
}

// MARK: - JSON helpers

nonisolated enum NotebookJSON {
    static func encode<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value),
            let text = String(data: data, encoding: .utf8)
        else { return "[]" }
        return text
    }

    static func decode<T: Decodable>(_ type: T.Type, _ text: String?) -> T? {
        guard let text, let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
