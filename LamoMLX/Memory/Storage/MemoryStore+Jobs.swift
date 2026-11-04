import Foundation
import GRDB

extension MemoryStore {
    /// Queues a job unless an identical one is already pending or running.
    /// Idempotency is by payload, which contains the message IDs and prompt
    /// version rather than the transcript itself.
    @discardableResult
    func enqueue(_ job: MemoryJob) throws -> Bool {
        try database.queue.write { db in
            let exists = try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM memory_jobs
                    WHERE kind = ? AND payload = ? AND status IN ('pending', 'running')
                    """,
                arguments: [job.kind.rawValue, job.payload]) ?? 0
            guard exists == 0 else { return false }
            try db.execute(
                sql: """
                    INSERT INTO memory_jobs
                        (id, conversation_id, kind, payload, status, attempts,
                         next_attempt_at, created_at, updated_at)
                    VALUES (?, ?, ?, ?, 'pending', ?, ?, ?, ?)
                    """,
                arguments: [
                    job.id.uuidString, job.conversationID?.uuidString, job.kind.rawValue,
                    job.payload, job.attempts, job.nextAttemptAt?.timeIntervalSince1970,
                    job.createdAt.timeIntervalSince1970, job.updatedAt.timeIntervalSince1970,
                ])
            return true
        }
    }

    /// Picks the oldest due job and atomically marks it running. Callers reset
    /// abandoned `running` jobs at launch, so one worker cannot steal another's.
    func nextJob(now: Date = Date()) throws -> MemoryJob? {
        try database.queue.write { db in
            guard let row = try Row.fetchOne(
                db,
                sql: """
                    SELECT * FROM memory_jobs
                    WHERE status = 'pending'
                      AND (next_attempt_at IS NULL OR next_attempt_at <= ?)
                    ORDER BY created_at ASC
                    LIMIT 1
                    """,
                arguments: [now.timeIntervalSince1970])
            else { return nil }

            let id = try MemoryRow.uuid(row, "id")
            try db.execute(
                sql: """
                    UPDATE memory_jobs
                    SET status = 'running', updated_at = ?
                    WHERE id = ?
                    """,
                arguments: [now.timeIntervalSince1970, id.uuidString])
            return try MemoryRow.job(row, status: .running, updatedAt: now)
        }
    }

    func finishJob(_ id: UUID) throws {
        try database.queue.write { db in
            try db.execute(
                sql: """
                    UPDATE memory_jobs SET status = 'done', updated_at = ?
                    WHERE id = ?
                    """,
                arguments: [Date().timeIntervalSince1970, id.uuidString])
        }
    }

    /// Two attempts total, then the job is surfaced as failed. `retryDelay`
    /// backs off the next attempt without losing the job.
    func failJob(_ id: UUID, retryDelay: TimeInterval = 30) throws {
        try database.queue.write { db in
            guard let attempts = try Int.fetchOne(
                db, sql: "SELECT attempts FROM memory_jobs WHERE id = ?",
                arguments: [id.uuidString])
            else { return }
            let nextAttempts = attempts + 1
            let status: MemoryJobStatus = nextAttempts >= 2 ? .failed : .pending
            let now = Date()
            try db.execute(
                sql: """
                    UPDATE memory_jobs
                    SET status = ?, attempts = ?, next_attempt_at = ?, updated_at = ?
                    WHERE id = ?
                    """,
                arguments: [
                    status.rawValue, nextAttempts,
                    status == .pending
                        ? now.addingTimeInterval(retryDelay).timeIntervalSince1970 : nil,
                    now.timeIntervalSince1970, id.uuidString,
                ])
        }
    }

    /// Puts a running job back without counting an attempt. Used when the
    /// model is not loaded yet: that is a deferred prerequisite, not a failure.
    func requeueJob(_ id: UUID) throws {
        try database.queue.write { db in
            try db.execute(
                sql: """
                    UPDATE memory_jobs
                    SET status = 'pending', next_attempt_at = NULL, updated_at = ?
                    WHERE id = ?
                    """,
                arguments: [Date().timeIntervalSince1970, id.uuidString])
        }
    }

    /// A process killed mid-job leaves `running` rows behind. They are safe to
    /// retry because the payload is idempotent.
    func resetRunningJobs() throws {
        try database.queue.write { db in
            try db.execute(
                sql: """
                    UPDATE memory_jobs SET status = 'pending', updated_at = ?
                    WHERE status = 'running'
                    """,
                arguments: [Date().timeIntervalSince1970])
        }
    }

    func cancelJobs(conversationID: UUID) throws {
        try database.queue.write { db in
            try db.execute(
                sql: """
                    DELETE FROM memory_jobs
                    WHERE conversation_id = ? AND status IN ('pending', 'running')
                    """,
                arguments: [conversationID.uuidString])
        }
    }

    func pendingJobCount() throws -> Int {
        try database.queue.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM memory_jobs WHERE status IN ('pending', 'running')"
            ) ?? 0
        }
    }

    func failedJobCount() throws -> Int {
        try database.queue.read { db in
            try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM memory_jobs WHERE status = 'failed'") ?? 0
        }
    }

    /// Removes completed jobs once they are no longer useful for diagnostics.
    func pruneFinishedJobs(olderThan date: Date) throws {
        try database.queue.write { db in
            try db.execute(
                sql: """
                    DELETE FROM memory_jobs
                    WHERE status IN ('done', 'failed') AND updated_at < ?
                    """,
                arguments: [date.timeIntervalSince1970])
        }
    }
}

extension MemoryRow {
    nonisolated static func job(
        _ row: Row, status: MemoryJobStatus? = nil, updatedAt: Date? = nil
    ) throws -> MemoryJob {
        let createdAt = Date(
            timeIntervalSince1970: try row.decode(Double.self, forColumn: "created_at"))
        let storedUpdatedAt = Date(
            timeIntervalSince1970: try row.decode(Double.self, forColumn: "updated_at"))
        let nextAttemptAt = try row.decode(
            Double?.self, forColumn: "next_attempt_at"
        ).map { Date(timeIntervalSince1970: $0) }
        let storedStatus = try row.decode(String.self, forColumn: "status")
        return MemoryJob(
            id: try uuid(row, "id"),
            conversationID: try optionalUUID(row, "conversation_id"),
            kind: MemoryJobKind(rawValue: try row.decode(String.self, forColumn: "kind"))
                ?? .extraction,
            payload: try row.decode(String.self, forColumn: "payload"),
            status: status ?? MemoryJobStatus(rawValue: storedStatus) ?? .pending,
            attempts: try row.decode(Int.self, forColumn: "attempts"),
            nextAttemptAt: nextAttemptAt,
            createdAt: createdAt,
            updatedAt: updatedAt ?? storedUpdatedAt)
    }
}
