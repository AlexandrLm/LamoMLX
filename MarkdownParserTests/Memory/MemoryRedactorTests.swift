import Foundation
import Testing

@testable import LamoMLX

struct MemoryRedactorTests {
    @Test func masksEachSensitiveCategory() {
        let cases: [(String, String, String)] = [
            (
                "моя карта 4111 1111 1111 1111, срок 12/28",
                "4111 1111 1111 1111", MemoryRedactor.cardPlaceholder
            ),
            ("номер заказа 1234567890123", "1234567890123", MemoryRedactor.numberPlaceholder),
            ("пиши на ivan.petrov@example.com", "ivan.petrov@example.com",
                MemoryRedactor.emailPlaceholder),
            ("ключ sk-proj-AbCdEf0123456789GhIjKlMn", "AbCdEf0123456789GhIjKlMn",
                MemoryRedactor.secretPlaceholder),
            (
                "токен ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789",
                "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789", MemoryRedactor.secretPlaceholder
            ),
            ("мой пароль: hunter2xyz", "hunter2xyz", MemoryRedactor.secretPlaceholder),
        ]

        for (text, secret, placeholder) in cases {
            let result = MemoryRedactor.redact(text)
            #expect(result.wasRedacted, "not redacted: \(text)")
            #expect(!result.text.contains(secret), "secret survived: \(text)")
            #expect(result.text.contains(placeholder), "wrong placeholder: \(text)")
        }
    }

    @Test func keepsSafeTextIntact() {
        let safe = "я люблю Swift и предпочитаю тёмную тему"
        let result = MemoryRedactor.redact(safe)
        #expect(!result.wasRedacted)
        #expect(result.text == safe)
    }

    @Test func preservesOtherLinesAndIsIdempotent() {
        let raw = "Password:\r\nAssistant: ok\r\npwd: sk-12345678901ABCDEF"
        let result = MemoryRedactor.redact(raw)
        #expect(result.text == "Password:\r\nAssistant: ok\r\npwd: [redacted:secret]")
        #expect(MemoryRedactor.redact(result.text).wasRedacted == false)
        #expect(MemoryRedactor.redact("12345678901@example.com").text == "[redacted:email]")
    }

    @Test func chunkBuilderRedactsBeforeHashing() throws {
        let chunk = try #require(
            ConversationChunkBuilder.liveChunk(
                conversationID: UUID(),
                messages: [
                    ChatMessage(role: .user, text: "мой пароль: hunter2xyz"),
                    ChatMessage(role: .assistant, text: "Понял."),
                ]))
        #expect(!chunk.text.contains("hunter2xyz"))
        #expect(chunk.text.contains(MemoryRedactor.secretPlaceholder))
        #expect(chunk.normalizedText == MemoryTextNormalizer.normalize(chunk.text))
    }

    @Test func cleanupRewritesChunksFTSAndDropsVectors() async throws {
        let store = try MemoryStore.inMemory()
        let chunkID = UUID()
        let raw = "мой пароль: hunter2xyz"
        let normalized = MemoryTextNormalizer.normalize(raw)

        try await store.database.queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO conversation_chunks
                        (id, conversation_id, message_ids, text, normalized_text,
                         created_at, content_hash, seq)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    chunkID.uuidString, UUID().uuidString, #"["index-0"]"#, raw,
                    normalized, 1_000, MemoryContentHash.hash(raw), 0,
                ])
            try db.execute(
                sql: """
                    INSERT INTO chunks_fts (chunk_id, text, normalized_text)
                    VALUES (?, ?, ?)
                    """,
                arguments: [chunkID.uuidString, raw, normalized])
            try db.execute(
                sql: """
                    INSERT INTO chunk_embeddings
                        (chunk_id, provider, model_id, dim, version, vector,
                         created_at, updated_at, content_hash)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    chunkID.uuidString, "embedding_gemma", "test", 3, 1,
                    Data([1, 2, 3]), 1_000, 1_000, MemoryContentHash.hash(raw),
                ])
        }

        let changed = try await store.database.queue.write { db in
            try MemoryMigrations.redactStoredChunks(db)
        }
        #expect(changed == 1)

        let (text, ftsText, vectors) = try await store.database.queue.read { db in
            (
                try String.fetchOne(
                    db, sql: "SELECT text FROM conversation_chunks WHERE id = ?",
                    arguments: [chunkID.uuidString]),
                try String.fetchOne(
                    db, sql: "SELECT text FROM chunks_fts WHERE chunk_id = ?",
                    arguments: [chunkID.uuidString]),
                try Int.fetchOne(
                    db, sql: "SELECT COUNT(*) FROM chunk_embeddings WHERE chunk_id = ?",
                    arguments: [chunkID.uuidString]) ?? 0
            )
        }
        #expect(text?.contains("hunter2xyz") == false)
        #expect(text?.contains(MemoryRedactor.secretPlaceholder) == true)
        #expect(ftsText == text)
        #expect(vectors == 0)

        let secondPass = try await store.database.queue.write { db in
            try MemoryMigrations.redactStoredChunks(db)
        }
        #expect(secondPass == 0)
    }
}
