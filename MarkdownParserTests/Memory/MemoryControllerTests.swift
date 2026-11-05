import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct MemoryControllerTests {
    private func makeController() throws -> (MemoryController, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXMemoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let settings = MemorySettings(
            maxActiveMemories: 2_000,
            retentionDays: 180,
            embeddingModelID: MemoryEmbeddingModel.repositoryID,
            embeddingDimensions: 768)
        let controller = MemoryController(
            engine: SilentEngine(),
            historyStore: ChatHistoryStore(directory: directory),
            settings: settings)
        return (controller, directory)
    }

    @Test func searchFindsFactsAndPastConversations() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try MemoryStore(directory: directory)
        let fact = MemoryItem(
            kind: .semantic,
            text: "Пользователь обсуждал локальный инференс MLX")
        try await store.insert(
            fact,
            sources: [MemorySource(memoryID: fact.id, quote: fact.text)])

        let chat = UUID()
        try await store.insertChunk(
            ConversationChunk(
                conversationID: chat,
                messageIDs: ["index-0"],
                text: "Пользователь: выбрали MLX для инференса"))

        let results = await controller.search(query: "инференс")
        #expect(results.contains { $0.kind == .fact && $0.text.contains("MLX") })
        #expect(
            results.contains {
                $0.kind == .conversation && $0.conversationID == chat
            })
    }

    @Test func backfillIndexesEveryConversationWithoutSettings() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let history = ChatHistoryStore(directory: directory)
        history.save([
            StoredConversation(
                title: "Первый",
                messages: [
                    StoredChatMessage(role: "user", text: "Обсуждали MLX", reasoning: ""),
                    StoredChatMessage(role: "assistant", text: "Да, выбрали MLX.", reasoning: ""),
                ]),
            StoredConversation(
                title: "Второй",
                messages: [
                    StoredChatMessage(role: "user", text: "Ещё раз про MLX", reasoning: ""),
                    StoredChatMessage(role: "assistant", text: "MLX подходит.", reasoning: ""),
                ]),
        ])

        let inserted = await controller.backfillHistory(force: true)
        #expect(inserted == 2)
        #expect(await controller.stats.indexedConversations == 2)

        let results = await controller.search(query: "MLX")
        #expect(results.count == 2)
        #expect(results.allSatisfy { $0.kind == .conversation })
    }

    @Test func clearAllRemovesFactsChunksAndJobs() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try MemoryStore(directory: directory)
        let fact = MemoryItem(kind: .semantic, text: "Факт для очистки")
        try await store.insert(
            fact, sources: [MemorySource(memoryID: fact.id, quote: fact.text)])
        try await store.insertChunk(
            ConversationChunk(
                conversationID: UUID(),
                messageIDs: ["index-0"],
                text: "Пользователь: фрагмент"))
        _ = try await store.enqueue(
            MemoryJob(kind: .embeddingBuild, payload: "{}"))

        await controller.clearAll()
        #expect(await controller.stats.total == 0)
        #expect(await controller.stats.chunks == 0)
        #expect(await controller.stats.pendingJobs == 0)
    }
}

/// The controller must work without MLX in unit tests; extraction is not
/// exercised here, so completions return an empty string.
private final class SilentEngine: InferenceEngineProtocol {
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
