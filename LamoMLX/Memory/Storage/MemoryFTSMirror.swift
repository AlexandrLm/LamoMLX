import Foundation
import GRDB

/// The single place that writes the standalone FTS mirrors. Both tables use
/// manual mirroring (no triggers), and a missed delete used to leave ghost
/// hits. Search queries still reference the tables directly; this type only
/// owns the write side.
nonisolated enum MemoryFTSMirror {
    // MARK: - Facts

    static func replaceFact(_ db: Database, item: MemoryItem) throws {
        try deleteFacts(db, ids: [item.id.uuidString])
        try insertFactV1(
            db, id: item.id.uuidString, text: item.text,
            normalized: item.normalizedText, tags: item.tags)
        try insertFactV2(db, id: item.id.uuidString, text: item.text, tags: item.tags)
    }

    static func insertFactV1(
        _ db: Database, id: String, text: String, normalized: String, tags: [String]
    ) throws {
        try db.execute(
            sql: """
                INSERT INTO memories_fts (memory_id, text, normalized_text, tags)
                VALUES (?, ?, ?, ?)
                """,
            arguments: [id, text, normalized, tags.joined(separator: " ")])
    }

    static func insertFactV2(
        _ db: Database, id: String, text: String, tags: [String]
    ) throws {
        try db.execute(
            sql: "INSERT INTO memories_fts2 (memory_id, text, tags) VALUES (?, ?, ?)",
            arguments: [id, text, tags.joined(separator: " ")])
    }

    static func deleteFacts(_ db: Database, ids: [String]) throws {
        guard !ids.isEmpty else { return }
        let placeholders = Array(repeating: "?", count: ids.count)
            .joined(separator: ",")
        try db.execute(
            sql: "DELETE FROM memories_fts WHERE memory_id IN (\(placeholders))",
            arguments: StatementArguments(ids))
        try db.execute(
            sql: "DELETE FROM memories_fts2 WHERE memory_id IN (\(placeholders))",
            arguments: StatementArguments(ids))
    }

    static func deleteAllFacts(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM memories_fts")
        try db.execute(sql: "DELETE FROM memories_fts2")
    }

    // MARK: - Chunks

    static func insertChunk(_ db: Database, chunk: ConversationChunk) throws {
        try insertChunkV1(
            db, id: chunk.id.uuidString, text: chunk.text, normalized: chunk.normalizedText)
        try insertChunkV2(
            db, id: chunk.id.uuidString, user: chunk.userText, assistant: chunk.assistantText)
    }

    static func insertChunkV1(
        _ db: Database, id: String, text: String, normalized: String
    ) throws {
        try db.execute(
            sql: """
                INSERT INTO chunks_fts (chunk_id, text, normalized_text)
                VALUES (?, ?, ?)
                """,
            arguments: [id, text, normalized])
    }

    static func insertChunkV2(
        _ db: Database, id: String, user: String, assistant: String
    ) throws {
        try db.execute(
            sql: "INSERT INTO chunks_fts2 (chunk_id, user_text, assistant_text) VALUES (?, ?, ?)",
            arguments: [id, user, assistant])
    }

    static func deleteChunks(_ db: Database, ids: [String]) throws {
        guard !ids.isEmpty else { return }
        let placeholders = Array(repeating: "?", count: ids.count)
            .joined(separator: ",")
        try db.execute(
            sql: "DELETE FROM chunks_fts WHERE chunk_id IN (\(placeholders))",
            arguments: StatementArguments(ids))
        try db.execute(
            sql: "DELETE FROM chunks_fts2 WHERE chunk_id IN (\(placeholders))",
            arguments: StatementArguments(ids))
    }

    static func deleteChunks(_ db: Database, conversationID: UUID) throws {
        for table in ["chunks_fts", "chunks_fts2"] {
            try db.execute(
                sql: """
                    DELETE FROM \(table) WHERE chunk_id IN (
                        SELECT id FROM conversation_chunks WHERE conversation_id = ?
                    )
                    """,
                arguments: [conversationID.uuidString])
        }
    }

    /// Removes the mirror row for the chunk that contained one retried message.
    static func deleteChunks(
        _ db: Database,
        conversationID: UUID,
        containingMessageIndex index: Int
    ) throws {
        let pattern = "%\"index-\(index)\"%"
        for table in ["chunks_fts", "chunks_fts2"] {
            try db.execute(
                sql: """
                    DELETE FROM \(table) WHERE chunk_id IN (
                        SELECT id FROM conversation_chunks
                        WHERE conversation_id = ? AND message_ids LIKE ?
                    )
                    """,
                arguments: [conversationID.uuidString, pattern])
        }
    }

    static func deleteAllChunks(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM chunks_fts")
        try db.execute(sql: "DELETE FROM chunks_fts2")
    }
}
