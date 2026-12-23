import Foundation
import GRDB
import os

/// SQLite history: one row per chat, images as files beside the database.
///
/// A turn rewrites only its own chat, and an image is written once. Images
/// are memory-mapped on load, so photos of old chats take no memory next to
/// the model until they are shown.
nonisolated final class ChatHistoryStore: Sendable {
    static let fileName = "chats.sqlite"
    /// Composer content of a chat that has not been saved yet.
    static let newChatDraftKey = "new"
    /// The JSON file of older builds is kept this long after its import.
    static let importedArchiveLifetime: TimeInterval = 30 * 24 * 3_600

    /// Shared directory for app data (`Application Support/LamoMLX` or a test
    /// temporary directory).
    let directory: URL
    /// Set when chats cannot be kept: the store then works in memory only.
    let storageError: String?
    private let database: DatabaseQueue
    private let media: ChatMediaStore

    convenience init() {
        let manager = FileManager.default
        let base =
            manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? manager.temporaryDirectory
        self.init(directory: base.appendingPathComponent("LamoMLX", isDirectory: true))
    }

    init(directory: URL) {
        self.directory = directory
        media = ChatMediaStore(
            directory: directory.appendingPathComponent("ChatMedia", isDirectory: true))
        let opened = Self.open(in: directory)
        database = opened.database
        storageError = opened.error
        importJSONArchive()
    }

    // MARK: - Chats

    /// Every chat, newest first. A row that cannot be read is skipped and
    /// left in the database: nothing but an explicit delete removes a chat.
    func load() -> [StoredConversation] {
        let rows: [(id: String, payload: Data)]
        do {
            rows = try database.read { db in
                try Row.fetchAll(
                    db, sql: "SELECT id, payload FROM conversations ORDER BY updated_at DESC"
                ).map { ($0["id"], $0["payload"]) }
            }
        } catch {
            AppLog.history.error("Loading chats failed: \(error, privacy: .public)")
            return []
        }
        let decoder = media.decoder()
        return rows.compactMap { row in
            do {
                return try decoder.decode(StoredConversation.self, from: row.payload)
            } catch {
                AppLog.history.error(
                    "Chat \(row.id, privacy: .public) is unreadable: \(error, privacy: .public)")
                return nil
            }
        }
    }

    func upsert(_ conversations: [StoredConversation]) throws {
        try apply(conversations.map { .upsert($0) })
    }

    func delete(_ ids: [UUID]) throws {
        try apply(ids.map { .delete($0) })
    }

    nonisolated enum Change: Sendable {
        case upsert(StoredConversation)
        case delete(UUID)
        /// `nil` or an empty draft removes the row.
        case draft(key: String, ChatDraft?)
    }

    /// Writes all changes in one transaction, then removes image files that
    /// nothing refers to any more.
    func apply(_ changes: [Change]) throws {
        guard !changes.isEmpty else { return }
        let candidates = try database.write { db in
            var released = Set<String>()
            for change in changes {
                switch change {
                case .upsert(let conversation):
                    let (payload, files) = try media.encode(conversation)
                    try db.execute(
                        sql: """
                            INSERT INTO conversations (id, title, updated_at, payload)
                            VALUES (?, ?, ?, ?)
                            ON CONFLICT(id) DO UPDATE SET
                                title = excluded.title, updated_at = excluded.updated_at,
                                payload = excluded.payload
                            """,
                        arguments: [
                            conversation.id.uuidString, conversation.title,
                            conversation.updatedAt.timeIntervalSince1970, payload,
                        ])
                    released.formUnion(
                        try Self.replaceFiles(files, of: conversation.id.uuidString, in: db))
                case .delete(let id):
                    let key = id.uuidString
                    try db.execute(sql: "DELETE FROM conversations WHERE id = ?", arguments: [key])
                    try db.execute(sql: "DELETE FROM drafts WHERE key = ?", arguments: [key])
                    released.formUnion(try Self.replaceFiles([], of: key, in: db))
                    released.formUnion(
                        try Self.replaceFiles([], of: Self.draftOwner(key), in: db))
                case .draft(let key, let draft):
                    var files = Set<String>()
                    if let draft, !draft.isEmpty {
                        let encoded = try media.encode(draft)
                        files = encoded.files
                        try db.execute(
                            sql: "INSERT OR REPLACE INTO drafts (key, payload) VALUES (?, ?)",
                            arguments: [key, encoded.payload])
                    } else {
                        try db.execute(sql: "DELETE FROM drafts WHERE key = ?", arguments: [key])
                    }
                    released.formUnion(
                        try Self.replaceFiles(files, of: Self.draftOwner(key), in: db))
                }
            }
            return released
        }
        removeUnreferenced(candidates)
    }

    // MARK: - Drafts

    func loadDrafts() -> [String: ChatDraft] {
        do {
            let rows = try database.read { db in
                try Row.fetchAll(db, sql: "SELECT key, payload FROM drafts").map {
                    ($0["key"] as String, $0["payload"] as Data)
                }
            }
            let decoder = media.decoder()
            return rows.reduce(into: [:]) { drafts, row in
                drafts[row.0] = try? decoder.decode(ChatDraft.self, from: row.1)
            }
        } catch {
            AppLog.history.error("Loading drafts failed: \(error, privacy: .public)")
            return [:]
        }
    }

    // MARK: - Image files

    private static func draftOwner(_ key: String) -> String { "draft:" + key }

    /// Records the files `owner` uses now and returns those it stopped using.
    private static func replaceFiles(
        _ files: Set<String>, of owner: String, in db: Database
    ) throws -> Set<String> {
        let previous = try Set(
            String.fetchAll(
                db, sql: "SELECT file FROM media_refs WHERE owner = ?", arguments: [owner]))
        guard previous != files else { return [] }
        try db.execute(sql: "DELETE FROM media_refs WHERE owner = ?", arguments: [owner])
        for file in files {
            try db.execute(
                sql: "INSERT INTO media_refs (owner, file) VALUES (?, ?)", arguments: [owner, file])
        }
        return previous.subtracting(files)
    }

    /// The same photo can be in several chats, so a file goes only when its
    /// last reference does. Runs inside the write queue: no other write can
    /// start using a file between the check and the removal.
    private func removeUnreferenced(_ files: Set<String>) {
        guard !files.isEmpty else { return }
        do {
            try database.write { db in
                for file in files {
                    let isUsed = try Bool.fetchOne(
                        db, sql: "SELECT EXISTS(SELECT 1 FROM media_refs WHERE file = ?)",
                        arguments: [file])
                    if isUsed == false { media.remove(file) }
                }
            }
        } catch {
            AppLog.history.error("Removing old images failed: \(error, privacy: .public)")
        }
    }

    // MARK: - Opening

    private static func open(in directory: URL) -> (database: DatabaseQueue, error: String?) {
        let url = directory.appendingPathComponent(fileName)
        do {
            return (try openDatabase(at: url), nil)
        } catch let error as DatabaseError
            where [.SQLITE_CORRUPT, .SQLITE_NOTADB].contains(error.resultCode)
        {
            // Never overwrite a damaged file: it may still be recoverable.
            AppLog.history.fault("Chat database is damaged: \(error, privacy: .public)")
            quarantine(url)
            if let database = try? openDatabase(at: url) { return (database, nil) }
            return (inMemoryDatabase(), error.localizedDescription)
        } catch {
            AppLog.history.fault("Chat database did not open: \(error, privacy: .public)")
            return (inMemoryDatabase(), error.localizedDescription)
        }
    }

    private static func openDatabase(at url: URL) throws -> DatabaseQueue {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.journalMode = .wal
        configuration.busyMode = .timeout(5)
        let database = try DatabaseQueue(path: url.path, configuration: configuration)
        try migrator.migrate(database)
        return database
    }

    private static func inMemoryDatabase() -> DatabaseQueue {
        do {
            let database = try DatabaseQueue()
            try migrator.migrate(database)
            return database
        } catch {
            preconditionFailure("SQLite cannot create an in-memory database: \(error)")
        }
    }

    private static func quarantine(_ url: URL) {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.moveItem(
                atPath: url.path + suffix,
                toPath: url.deletingLastPathComponent()
                    .appendingPathComponent("chats.corrupt-\(stamp).sqlite\(suffix)").path)
        }
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(
                sql: """
                    CREATE TABLE conversations (
                        id TEXT PRIMARY KEY,
                        title TEXT NOT NULL,
                        updated_at DOUBLE NOT NULL,
                        payload BLOB NOT NULL
                    );
                    CREATE INDEX conversations_updated ON conversations(updated_at);
                    CREATE TABLE drafts (
                        key TEXT PRIMARY KEY,
                        payload BLOB NOT NULL
                    );
                    CREATE TABLE media_refs (
                        owner TEXT NOT NULL,
                        file TEXT NOT NULL,
                        PRIMARY KEY (owner, file)
                    ) WITHOUT ROWID;
                    CREATE INDEX media_refs_file ON media_refs(file);
                    """)
        }
        return migrator
    }

    // MARK: - Import from JSON

    /// Moves chats of older builds into the database. A chat is replaced only
    /// by a newer copy, so running an old build in between loses nothing.
    private func importJSONArchive() {
        guard storageError == nil else { return }
        let archive = ChatHistoryJSONArchive(directory: directory)
        archive.removeImported(olderThan: Self.importedArchiveLifetime)
        let chats = archive.load()
        guard !chats.isEmpty else { return }
        do {
            let known = try database.read { db in
                try Row.fetchAll(db, sql: "SELECT id, updated_at FROM conversations")
                    .reduce(into: [String: Double]()) { $0[$1["id"]] = $1["updated_at"] }
            }
            let fresh = chats.filter { chat in
                guard let saved = known[chat.id.uuidString] else { return true }
                return chat.updatedAt.timeIntervalSince1970 > saved
            }
            try upsert(fresh.map(\.withImagesAsAttachments))
            // The archive leaves its place only after the transaction and a
            // read-back of every chat it held.
            let stored = Set(load().map(\.id))
            guard chats.allSatisfy({ stored.contains($0.id) }) else {
                AppLog.history.error("Some imported chats did not read back; keeping the JSON file")
                return
            }
            archive.markImported()
            AppLog.history.notice("Imported \(fresh.count, privacy: .public) chats from JSON")
        } catch {
            AppLog.history.error("Importing chats failed: \(error, privacy: .public)")
        }
    }

    // MARK: - Legacy memory archive

    /// Earlier builds kept a passive memory archive in `memory.sqlite` next
    /// to the history: excerpts of past chats and facts extracted from them.
    /// The feature is gone, so its database, WAL files, backup and any
    /// quarantined copies are deleted instead of lingering on disk. Missing
    /// files are the normal case and cost one directory listing.
    func removeLegacyMemoryArchive() {
        let manager = FileManager.default
        guard
            let names = try? manager.contentsOfDirectory(atPath: directory.path)
        else { return }
        for name in names where Self.isLegacyMemoryFile(name) {
            try? manager.removeItem(at: directory.appendingPathComponent(name))
        }
        for key in Self.legacyMemoryDefaultsKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static let legacyMemoryDefaultsKeys = ["memorySettings.v1", "memoryFlags.v1"]

    static func isLegacyMemoryFile(_ name: String) -> Bool {
        name.hasPrefix("memory.sqlite") || name.hasPrefix("memory.corrupt-")
    }
}

extension StoredConversation {
    /// Builds before attachments stored bare image data in `images`.
    nonisolated fileprivate var withImagesAsAttachments: StoredConversation {
        var copy = self
        for index in copy.messages.indices {
            guard let images = copy.messages[index].images else { continue }
            if copy.messages[index].attachments == nil {
                copy.messages[index].attachments = images.map { .image(ChatImage(data: $0)) }
            }
            copy.messages[index].images = nil
        }
        return copy
    }
}
