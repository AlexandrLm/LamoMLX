import Foundation
import Testing

@testable import LamoMLX

struct MemoryContentHashTests {
    @Test func hashIsStableAndSensitiveToTextChanges() {
        let first = MemoryContentHash.hash("Пользователь любит зелёный чай")
        let same = MemoryContentHash.hash("Пользователь любит зелёный чай")
        let edited = MemoryContentHash.hash("Пользователь любит чёрный чай")

        #expect(first == same)
        #expect(first != edited)
        #expect(!first.isEmpty)
    }
}

struct MemoryVectorFreshnessTests {
    @Test func editedTextIsMissingAndStaleUntilReindexed() async throws {
        let store = try MemoryStore.inMemory()
        var item = MemoryItem(
            kind: .semantic,
            text: "Пользователь предпочитает зелёный чай")
        try await store.insert(item, sources: [])

        let space = try await store.beginSpace(
            provider: .embeddingGemma, modelID: "test-hash", dim: 3)
        try await store.storeEmbedding(
            memoryID: item.id,
            space: space,
            vector: MemoryVectorCodec.normalized([1, 0, 0])!)

        #expect(try await store.activeEmbeddings(space: space)[item.id] != nil)
        #expect(try await store.missingActiveMemoryIDs(space: space).isEmpty)
        #expect(try await store.staleVectorCount(space: space) == 0)

        item.text = "Пользователь предпочитает чёрный чай"
        item.normalizedText = MemoryTextNormalizer.normalize(item.text)
        item.updatedAt = Date()
        try await store.update(item)

        #expect(try await store.activeEmbeddings(space: space)[item.id] == nil)
        #expect(try await store.missingActiveMemoryIDs(space: space).contains(item.id))
        #expect(try await store.staleVectorCount(space: space) == 1)
        // A stale row is not a complete vector, so it must not activate the
        // space before the indexer replaces it.
        await #expect(throws: MemoryError.self) {
            try await store.activateSpace(space)
        }

        try await store.storeEmbedding(
            memoryID: item.id,
            space: space,
            vector: MemoryVectorCodec.normalized([0, 1, 0])!)
        #expect(try await store.staleVectorCount(space: space) == 0)
        #expect(try await store.activateSpace(space) == true)
    }

    @Test func chunkEmbeddingRecordsItsContentHash() async throws {
        let store = try MemoryStore.inMemory()
        let chunk = ConversationChunk(
            conversationID: UUID(),
            messageIDs: ["index-0", "index-1"],
            text: "User: расскажи про MLX\nAssistant: MLX работает локально")
        try await store.insertChunk(chunk)

        let space = try await store.beginSpace(
            provider: .naturalLanguage, modelID: "test-nl", dim: 3)
        try await store.storeChunkEmbedding(
            chunkID: chunk.id,
            space: space,
            vector: MemoryVectorCodec.normalized([1, 0, 0])!)

        #expect(try await store.activeChunkEmbeddings(space: space)[chunk.id] != nil)
        #expect(try await store.missingChunkIDs(space: space).isEmpty)
        #expect(try await store.staleVectorCount(space: space) == 0)
    }

    @Test func databaseFileIsExcludedFromBackup() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXMemoryBackupTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MemoryStore(directory: directory)

        let fileURL = await store.database.fileURL
        let values = try fileURL.resourceValues(
            forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test func migrationAddsContentHashColumnsAndFinishesAtVersionTen() async throws {
        let store = try MemoryStore.inMemory()
        for table in [
            "memories", "conversation_chunks", "memory_embeddings", "chunk_embeddings",
        ] {
            let columns = try await store.database.queue.read { db in
                try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('\(table)')")
            }
            #expect(columns.contains("content_hash"), "missing hash on \(table)")
        }
        let version = try await store.database.queue.read { db in
            try Int.fetchOne(db, sql: "PRAGMA user_version")
        }
        #expect(version == 10)
    }
}

@MainActor
struct MemoryExtractionSchedulerTests {
    @Test func sameTurnIsScheduledOnlyOnce() {
        let scheduler = MemoryExtractionScheduler()
        let conversationID = UUID()
        let messages = [
            ChatMessage(role: .user, text: "Проект использует MLX"),
            ChatMessage(role: .assistant, text: "Да, локальный инференс"),
        ]

        #expect(scheduler.job(conversationID: conversationID, messages: messages) != nil)
        #expect(scheduler.job(conversationID: conversationID, messages: messages) == nil)

        scheduler.reset(conversationID: conversationID)
        #expect(scheduler.job(conversationID: conversationID, messages: messages) != nil)
    }

    @Test func incompleteTurnIsNotScheduled() {
        let scheduler = MemoryExtractionScheduler()
        let conversationID = UUID()

        #expect(
            scheduler.job(
                conversationID: conversationID,
                messages: [ChatMessage(role: .user, text: "Только вопрос")]) == nil)
        #expect(
            scheduler.job(
                conversationID: conversationID,
                messages: [
                    ChatMessage(role: .user, text: "Вопрос"),
                    ChatMessage(role: .assistant, text: "   "),
                ]) == nil)
    }
}

@MainActor
struct MemoryRetrievalEvaluationTests {
    @Test func keywordRetrievalFindsTheTopicAndSkipsUnrelatedFacts() async throws {
        let store = try MemoryStore.inMemory()
        let target = MemoryItem(
            kind: .semantic,
            text: "Проект использует MLX для локального инференса")
        let unrelated = MemoryItem(
            kind: .semantic,
            text: "Пользователь предпочитает зелёный чай")
        try await store.insert(target, sources: [])
        try await store.insert(unrelated, sources: [])

        let router = MemoryEmbeddingRouter(
            embedding: .shared,
            naturalLanguage: .shared,
            cache: MemoryEmbeddingCache())
        let retriever = MemoryRetriever(store: store, router: router)
        let response = await retriever.search(
            query: "MLX",
            primaryReady: false,
            primaryModelID: "test/no-gemma-checkpoint")

        #expect(response.results.contains { $0.id == target.id })
        #expect(response.results.contains { $0.id == unrelated.id } == false)
        #expect(response.diagnostics.mode == .keywordOnly)
        #expect(response.diagnostics.selected == response.results.count)
    }

    @Test func unrelatedKeywordsProduceNoResults() async throws {
        let store = try MemoryStore.inMemory()
        try await store.insert(
            MemoryItem(
                kind: .semantic,
                text: "Проект использует MLX для локального инференса"),
            sources: [])

        let router = MemoryEmbeddingRouter(
            embedding: .shared,
            naturalLanguage: .shared,
            cache: MemoryEmbeddingCache())
        let retriever = MemoryRetriever(store: store, router: router)
        let response = await retriever.search(
            query: "совершенно другое",
            primaryReady: false,
            primaryModelID: "test/no-gemma-checkpoint")

        #expect(response.results.isEmpty)
        #expect(response.diagnostics.selected == 0)
    }
}
