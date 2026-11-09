import Foundation
import Testing

@testable import LamoMLX

struct ConversationChunkBuilderTests {
    @Test func groupsTurnsAndResumesAtTheNextUserMessage() throws {
        let conversation = StoredConversation(
            title: "Тест",
            messages: [
                StoredChatMessage(role: "user", text: "Первый вопрос", reasoning: ""),
                StoredChatMessage(role: "assistant", text: "Первый ответ", reasoning: ""),
                StoredChatMessage(role: "user", text: "Второй вопрос", reasoning: ""),
                StoredChatMessage(role: "assistant", text: "Второй ответ", reasoning: ""),
            ])

        let first = ConversationChunkBuilder.storedChunks(
            for: conversation, startingAt: 0)
        #expect(first.chunks.count == 2)
        #expect(first.processedCount == 4)
        let firstChunk = try #require(first.chunks.first)
        #expect(firstChunk.text.contains("User: Первый вопрос"))
        #expect(firstChunk.text.contains("Assistant: Первый ответ"))

        let resumed = ConversationChunkBuilder.storedChunks(
            for: conversation, startingAt: 2)
        #expect(resumed.chunks.count == 1)
        let resumedChunk = try #require(resumed.chunks.first)
        #expect(resumedChunk.text.contains("Второй вопрос"))
        #expect(resumed.processedCount == 4)
    }

    @Test func liveTurnIncludesImagesAndSkipsEmptyAnswers() {
        let conversationID = UUID()
        let user = ChatMessage(
            role: .user,
            text: "",
            attachments: [.image(ChatImage(data: Data([0xFF, 0xD8, 0xFF])))])
        let assistant = ChatMessage(role: .assistant, text: "Вижу изображение.")
        let chunk = ConversationChunkBuilder.liveChunk(
            conversationID: conversationID, messages: [user, assistant])
        #expect(chunk?.text.contains("[image]") == true)
        #expect(chunk?.text.contains("Assistant: Вижу изображение.") == true)

        let empty = ConversationChunkBuilder.liveChunk(
            conversationID: conversationID,
            messages: [ChatMessage(role: .user, text: "Вопрос")])
        #expect(empty == nil)
    }

    @Test func backfillDoesNotLoopWhenThereIsNothingToIndex() {
        let conversation = StoredConversation(
            title: "Пусто",
            messages: [StoredChatMessage(role: "user", text: "", reasoning: "")])
        let result = ConversationChunkBuilder.storedChunks(
            for: conversation, startingAt: 0)
        #expect(result.chunks.isEmpty)
        #expect(result.processedCount == 1)
    }
}

struct MemoryChunkStoreTests {
    private func chunk(
        _ text: String, conversationID: UUID, keys: [String] = ["one"]
    ) -> ConversationChunk {
        ConversationChunk(
            conversationID: conversationID,
            messageIDs: keys,
            text: text)
    }

    @Test func insertsDeduplicatesAndDeletesByConversation() async throws {
        let store = try MemoryStore.inMemory()
        let conversationID = UUID()
        let item = chunk(
            "Пользователь: Обсуждали локальный инференс\nАссистент: Выбрали MLX",
            conversationID: conversationID)

        #expect(try await store.insertChunk(item))
        #expect(try await store.insertChunk(item) == false)
        #expect(try await store.chunkCount() == 1)
        #expect(try await store.searchChunksFTS("инференс").count == 1)
        #expect(try await store.chunks(excluding: conversationID).isEmpty)
        #expect(try await store.chunks(excluding: UUID()).count == 1)

        try await store.setIndexState(conversationID: conversationID, processedCount: 2)
        #expect(try await store.indexState(conversationID: conversationID) == 2)

        try await store.deleteChunks(conversationID: conversationID)
        #expect(try await store.chunkCount() == 0)
        #expect(try await store.searchChunksFTS("инференс").isEmpty)
        #expect(try await store.indexState(conversationID: conversationID) == 0)
    }

    @Test func retryRemovesOnlyTheChunkContainingTheMessage() async throws {
        let store = try MemoryStore.inMemory()
        let conversationID = UUID()
        let oldChunk = chunk(
            "Пользователь: вопрос\nАссистент: старый ответ",
            conversationID: conversationID,
            keys: ["index-0", "index-1"])
        let kept = chunk(
            "Пользователь: другой вопрос\nАссистент: другой ответ",
            conversationID: conversationID,
            keys: ["index-2", "index-3"])
        try await store.insertChunks([oldChunk, kept])

        try await store.deleteChunks(
            conversationID: conversationID, containingMessageIndex: 1)
        #expect(try await store.chunkCount() == 1)
        #expect(try await store.chunks(ids: [kept.id]).count == 1)
    }

    @Test func chunkEmbeddingsAreScopedToTheirSpace() async throws {
        let store = try MemoryStore.inMemory()
        let item = chunk(
            "Пользователь: факт", conversationID: UUID())
        try await store.insertChunk(item)

        let space = try await store.beginSpace(
            provider: .embeddingGemma, modelID: "test", dim: 4)
        #expect(try await store.missingChunkIDs(space: space) == [item.id])
        try await store.storeChunkEmbedding(
            chunkID: item.id, space: space, vector: [1, 0, 0, 0])

        #expect(try await store.missingChunkIDs(space: space).isEmpty)
        let vectors = try await store.activeChunkEmbeddings(space: space)
        #expect(vectors[item.id]?.count == 4)
    }

    @Test func chunkIndexKeepsOnlyTheNewestChunksPerConversation() async throws {
        let store = try MemoryStore.inMemory()
        let conversationID = UUID()
        let chunks = (0..<505).map { index in
            ConversationChunk(
                conversationID: conversationID,
                messageIDs: ["index-\(index)"],
                text: index == 0
                    ? "СтарыйУникальныйМаркер"
                    : index == 504 ? "НовыйУникальныйМаркер" : "Фрагмент \(index)",
                createdAt: Date(timeIntervalSince1970: Double(index)))
        }

        _ = try await store.insertChunks(chunks)

        #expect(
            try await store.chunkCount()
                == ConversationChunkBuilder.maxChunksPerConversation)
        #expect(try await store.searchChunksFTS("старыйуникальныймаркер").isEmpty)
        #expect(
            try await store.searchChunksFTS("новыйуникальныймаркер").count == 1)
    }
}
