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
