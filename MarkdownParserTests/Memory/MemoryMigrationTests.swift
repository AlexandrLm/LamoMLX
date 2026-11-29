import Foundation
import GRDB
import Testing

@testable import LamoMLX

struct MemoryMigrationTests {
    @Test func reopeningTheDatabaseKeepsMemories() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let item = MemoryItem(kind: .semantic, text: "Постоянный факт")
        do {
            let store = try MemoryStore(directory: directory)
            try await store.insert(item, sources: [])
        }

        let reopened = try MemoryStore(directory: directory)
        #expect(try await reopened.memory(id: item.id)?.text == item.text)
        #expect(try await reopened.searchFTS("постоянный").count == 1)
    }

    @Test func openingV5RedactsLegacyChunksAndKeepsBothIndexesSearchable() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("memory.sqlite")
        let fact = MemoryItem(kind: .semantic, text: "Постоянный факт о питомце")
        let chunkID = UUID()
        let conversationID = UUID()
        let raw = """
            User: Вчера обсуждали проект
            и купил собаку
            пароль:
            Assistant: Хорошо.
            Password: old-example-value
            """
        do {
            let legacy = try DatabaseQueue(path: file.path)
            try MemoryMigrations.migrator.migrate(legacy, upTo: "v5")
            try await legacy.write { db in
                try db.execute(
                    sql: """
                        INSERT INTO memories
                            (id, kind, text, normalized_text, tags, created_at, updated_at)
                        VALUES (?, 'semantic', ?, ?, ?, 1000, 1000)
                        """,
                    arguments: [fact.id.uuidString, fact.text, fact.normalizedText, #"["корги"]"#])
                try db.execute(
                    sql: """
                        INSERT INTO memories_fts (memory_id, text, normalized_text, tags)
                        VALUES (?, ?, ?, 'корги')
                        """,
                    arguments: [fact.id.uuidString, fact.text, fact.normalizedText])
                let normalized = MemoryTextNormalizer.normalize(raw)
                try db.execute(
                    sql: """
                        INSERT INTO conversation_chunks
                            (id, conversation_id, message_ids, text, normalized_text, created_at)
                        VALUES (?, ?, ?, ?, ?, 1000)
                        """,
                    arguments: [
                        chunkID.uuidString, conversationID.uuidString, #"["index-9","index-7"]"#,
                        raw, normalized,
                    ])
                try db.execute(
                    sql: "INSERT INTO chunks_fts (chunk_id, text, normalized_text) VALUES (?, ?, ?)",
                    arguments: [chunkID.uuidString, raw, normalized])
            }
        }

        let store = try MemoryStore(directory: directory)
        let chunk = try #require(try await store.chunk(id: chunkID))
        #expect(chunk.seq == 7)
        #expect(chunk.userText.contains("и купил собаку"))
        #expect(chunk.assistantText.contains("Хорошо."))
        #expect(chunk.assistantText.contains(MemoryRedactor.secretPlaceholder))
        #expect(!chunk.text.contains("old-example-value"))
        #expect(try await store.memories(search: "постоянный").map(\.id) == [fact.id])
        #expect(try await store.searchFTS("корги", useFTS2: true).map(\.memory.id) == [fact.id])
        #expect(try await store.searchChunksFTS("собаку", useFTS2: false).map(\.chunk.id) == [chunkID])
        #expect(try await store.searchChunksFTS("собаки", useFTS2: true).map(\.chunk.id) == [chunkID])
        #expect(try await store.searchChunksFTS("example", useFTS2: false).isEmpty)
        #expect(try await store.searchChunksFTS("example", useFTS2: true).isEmpty)

        let backup = file.appendingPathExtension("bak")
        #expect(try backup.resourceValues(forKeys: [.isExcludedFromBackupKey])
            .isExcludedFromBackup == true)
        let reopened = try MemoryStore(directory: directory)
        #expect(try await reopened.searchChunksFTS("собаки", useFTS2: true).count == 1)
    }

    @Test func corruptFileIsQuarantinedInsteadOfDeleted() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let fileURL = directory.appendingPathComponent("memory.sqlite")
        try Data("this is not a sqlite database".utf8).write(to: fileURL)

        let store = try MemoryStore(directory: directory)
        try await store.insert(
            MemoryItem(kind: .semantic, text: "Новая база работает"), sources: [])
        #expect(try await store.searchFTS("новая").count == 1)

        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)
        #expect(
            files.contains {
                $0.lastPathComponent.hasPrefix("memory.corrupt-")
                    && $0.pathExtension == "sqlite"
            })
    }

    @Test func deletedConversationRemovesItsQueuedJobs() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MemoryStore(directory: directory)
        let conversationID = UUID()

        try await store.enqueue(
            MemoryJob(
                conversationID: conversationID,
                kind: .extraction,
                payload: #"{"messageIDs":[]}"#))
        _ = try await store.removeSources(conversationID: conversationID)

        #expect(try await store.pendingJobCount() == 0)
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXMemoryMigrationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true)
        return url
    }
}
