import Foundation
import GRDB

extension MemoryStore {
    func isTombstoned(_ key: String) throws -> Bool {
        try database.queue.read { db in
            try Self.isTombstoned(db, key: key)
        }
    }

    static func isTombstoned(_ db: Database, key: String) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT EXISTS(SELECT 1 FROM tombstone WHERE key = ?)",
            arguments: [key]) ?? false
    }

    static func addTombstone(_ db: Database, key: String) throws {
        try db.execute(
            sql: "INSERT OR REPLACE INTO tombstone (key, created_at) VALUES (?, ?)",
            arguments: [key, Date().timeIntervalSince1970])
    }
}
