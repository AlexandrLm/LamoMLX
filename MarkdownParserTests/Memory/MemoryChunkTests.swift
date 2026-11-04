import Foundation
import Testing

@testable import LamoMLX

struct ConversationChunkBuilderTests {
    @Test func groupsTurnsAndResumesAtTheNextUserMessage() {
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
        #expect(first.chunks[0].text.contains("Пользователь: Первый вопрос"))
        #expect(first.chunks[0].text.contains("Ассистент: Первый ответ"))

        let resumed = ConversationChunkBuilder.storedChunks(
            for: conversation, startingAt: 2)
        #expect(resumed.chunks.count == 1)
        #expect(resumed.chunks[0].text.contains("Второй вопрос"))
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
        #expect(chunk?.text.contains("[изображение]") == true)
        #expect(chunk?.text.contains("Ассистент: Вижу изображение.") == true)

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
}

struct ConversationRankerTests {
    private func chunk(
        _ text: String, date: Date = Date()
    ) -> ConversationChunk {
        ConversationChunk(
            conversationID: UUID(),
            messageIDs: [UUID().uuidString],
            text: text,
            createdAt: date)
    }

    @Test func semanticAndKeywordRelevanceBeatIrrelevantRecentChatter() {
        let relevant = chunk(
            "Пользователь: Обсуждали переход на MLX\nАссистент: Выбрали MLX")
        let irrelevant = chunk(
            "Пользователь: Какая погода?\nАссистент: Солнечно")
        let query: [Float] = [1, 0]
        let ranked = ConversationRanker().rank(
            query: "MLX",
            chunks: [irrelevant, relevant],
            vectors: [
                relevant.id: [0.99, 0.01],
                irrelevant.id: [0, 1],
            ],
            queryVector: query,
            keywordScores: [
                relevant.id: -5,
                irrelevant.id: -0.1,
            ],
            mode: .embeddingGemma)

        #expect(ranked.first?.chunk.id == relevant.id)
    }

    @Test func contextBuilderStaysWithinBudget() {
        let ranked = (0..<5).map { index in
            RankedChunk(
                chunk: chunk(
                    "Пользователь: " + String(repeating: "факт \(index). ", count: 50)),
                score: 1,
                semantic: 1)
        }
        let block = ConversationContextBuilder.build(ranked, budgetTokens: 400)
        #expect(block != nil)
        #expect(ConversationContextBuilder.header == block?.components(separatedBy: "\n").first)
        let estimate = MemoryContextBuilder.estimatedTokens(block ?? "")
        #expect(estimate <= 400)
    }
}

@MainActor
struct MemoryHistoryBackfillTests {
    private func makeSettings(
        indexHistory: Bool = true,
        historyRetrieval: Bool = true
    ) -> MemorySettings {
        MemorySettings(
            isEnabled: true,
            autoExtraction: false,
            semanticRetrieval: false,
            naturalLanguageFallback: false,
            maxActiveMemories: 2_000,
            retrievalTokenBudget: 500,
            retentionDays: 180,
            embeddingModelID: MemoryEmbeddingModel.repositoryID,
            embeddingDimensions: 768,
            indexHistory: indexHistory,
            historyRetrieval: historyRetrieval)
    }

    @Test func shortConversationIsSearchableAfterBackfill() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXMemoryChunkTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let conversation = StoredConversation(
            title: "MLX",
            messages: [
                StoredChatMessage(
                    role: "user", text: "Обсуждали переход на MLX", reasoning: ""),
                StoredChatMessage(
                    role: "assistant", text: "Да, выбрали MLX.", reasoning: ""),
            ])
        let history = ChatHistoryStore(directory: directory)
        history.save([conversation])

        let controller = MemoryController(
            engine: ChunkSilentEngine(), historyStore: history, settings: makeSettings())
        let inserted = await controller.backfillHistory(force: true)
        #expect(inserted == 1)
        #expect(await controller.stats.chunks == 1)

        let otherChat = UUID()
        let block = await controller.contextBlock(
            for: "MLX",
            conversationID: otherChat,
            enabled: true,
            contextTokenLimit: 8_192)
        #expect(block?.contains("ПРОШЛЫЕ ДИАЛОГИ") == true)
        #expect(block?.contains("выбрали MLX") == true)

        let sameChat = await controller.contextBlock(
            for: "MLX",
            conversationID: conversation.id,
            enabled: true,
            contextTokenLimit: 8_192)
        #expect(sameChat == nil)

        _ = await controller.rememberExplicit(
            "Пользователь выбрал MLX", conversationID: nil, messageID: nil)
        let combined = await controller.contextBlock(
            for: "MLX",
            conversationID: otherChat,
            enabled: true,
            contextTokenLimit: 8_192)
        #expect(combined?.contains(ConversationContextBuilder.header) == true)
        #expect(combined?.contains(MemoryContextBuilder.header) == true)

        let meta = await controller.contextBlock(
            for: "что мы обсуждали?",
            conversationID: otherChat,
            enabled: true,
            contextTokenLimit: 8_192)
        #expect(meta?.contains("Обсуждали переход на MLX") == true)
    }

    @Test func disabledHistoryIndexingDoesNothing() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXMemoryChunkOffTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let history = ChatHistoryStore(directory: directory)
        history.save([
            StoredConversation(
                title: "Чат",
                messages: [
                    StoredChatMessage(role: "user", text: "Вопрос", reasoning: ""),
                    StoredChatMessage(role: "assistant", text: "Ответ", reasoning: ""),
                ])
        ])
        let controller = MemoryController(
            engine: ChunkSilentEngine(),
            historyStore: history,
            settings: makeSettings(indexHistory: false))
        #expect(await controller.backfillHistory(force: true) == 0)
        #expect(await controller.stats.chunks == 0)
    }
}


/// Local no-op engine for controller tests in this file.
private final class ChunkSilentEngine: InferenceEngineProtocol {
    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        progress(1)
    }

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in continuation.finish() }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }

    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
