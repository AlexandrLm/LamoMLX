import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct MemoryChatIntegrationTests {
    @Test func liveTurnIsIndexedWithoutFactExtraction() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXMemoryLiveChunkTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = RecordingEngine()
        let history = ChatHistoryStore(directory: directory)
        let settings = MemorySettings(
            isEnabled: true,
            autoExtraction: false,
            semanticRetrieval: false,
            naturalLanguageFallback: false,
            maxActiveMemories: 2_000,
            retrievalTokenBudget: 500,
            retentionDays: 180,
            embeddingModelID: MemoryEmbeddingModel.repositoryID,
            embeddingDimensions: 768,
            indexHistory: true,
            historyRetrieval: true)
        let memory = MemoryController(
            engine: engine, historyStore: history, settings: settings)
        let model = ChatModel(engine: engine, historyStore: history, memory: memory)
        model.phase = .ready

        model.draft = "расскажи про краткие ответы"
        model.send()
        await model.generationTask?.value

        // The chunk index runs in its own task after finishStreaming.
        for _ in 0..<20 {
            if await memory.stats.chunks > 0 { break }
            try? await Task.sleep(for: .milliseconds(25))
        }
        #expect(await memory.stats.chunks == 1)

        let block = await memory.contextBlock(
            for: "расскажи",
            conversationID: UUID(),
            enabled: true,
            contextTokenLimit: 8_192)
        #expect(block?.contains("PAST CONVERSATIONS") == true)
        #expect(block?.contains("расскажи про краткие ответы") == true)
    }

    @Test func retrievedMemoryIsPromptLocal() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXMemoryChatTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = RecordingEngine()
        let history = ChatHistoryStore(directory: directory)
        let settings = MemorySettings(
            isEnabled: true,
            autoExtraction: false,
            semanticRetrieval: false,
            naturalLanguageFallback: false,
            maxActiveMemories: 2_000,
            retrievalTokenBudget: 500,
            retentionDays: 180,
            embeddingModelID: MemoryEmbeddingModel.repositoryID,
            embeddingDimensions: 768)
        let memory = MemoryController(
            engine: engine, historyStore: history, settings: settings)
        let model = ChatModel(engine: engine, historyStore: history, memory: memory)
        model.phase = .ready

        _ = await memory.rememberExplicit(
            "Пользователь предпочитает краткие ответы",
            conversationID: nil,
            messageID: nil)

        model.draft = "расскажи про краткие ответы"
        model.send()
        await model.generationTask?.value

        let prompt = try #require(engine.lastPrompt)
        #expect(prompt.contains("[MEMORY CONTEXT"))
        #expect(prompt.contains("краткие ответы"))

        #expect(model.messages.first?.text == "расскажи про краткие ответы")
        #expect(model.messages.first?.text.contains("[MEMORY CONTEXT") == false)
        #expect(model.messages.last?.text == "Ответ")
    }
}

private final class RecordingEngine: InferenceEngineProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storedPrompt: String?

    var lastPrompt: String? {
        lock.lock()
        defer { lock.unlock() }
        return storedPrompt
    }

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
        record(prompt)
        return AsyncThrowingStream { continuation in
            continuation.yield(.text("Ответ"))
            continuation.yield(
                .info(
                    InferenceInfo(
                        tokensPerSecond: 10,
                        generatedTokens: 1,
                        stopReason: .stop)))
            continuation.finish()
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }

    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}

    private nonisolated func record(_ prompt: String) {
        lock.lock()
        storedPrompt = prompt
        lock.unlock()
    }
}
