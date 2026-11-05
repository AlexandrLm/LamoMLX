import Foundation
import Testing

@testable import LamoMLX

/// Load tests for the memory facade: many turns and writes at once, then check
/// the invariants the UI relies on (one row per exchange, one row per fact, a
/// wipe that stays wiped).
@MainActor
struct MemoryStressTests {
    private func makeController() throws -> (MemoryController, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXMemoryStress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let settings = MemorySettings(
            isEnabled: true,
            autoExtraction: false,
            semanticRetrieval: false,
            naturalLanguageFallback: false,
            maxActiveMemories: 5_000,
            retrievalTokenBudget: 500,
            retentionDays: 180,
            embeddingModelID: MemoryEmbeddingModel.repositoryID,
            embeddingDimensions: 768)
        let controller = MemoryController(
            engine: StressEngine(),
            historyStore: ChatHistoryStore(directory: directory),
            settings: settings)
        return (controller, directory)
    }

    private func waitForChunks(
        _ controller: MemoryController, expected: Int
    ) async {
        for _ in 0..<200 {
            await controller.refreshStats()
            if controller.stats.chunks == expected { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func replayedTurnsIndexEachExchangeOnce() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        let chats = (0..<8).map { _ in UUID() }
        var transcripts: [UUID: [ChatMessage]] = [:]
        for turn in 0..<12 {
            for chat in chats {
                var messages = transcripts[chat] ?? []
                messages.append(ChatMessage(role: .user, text: "Вопрос \(turn)"))
                messages.append(ChatMessage(role: .assistant, text: "Ответ \(turn)"))
                transcripts[chat] = messages
                // The same exchange can be indexed again after a retry or a
                // reopen; it must not create a second searchable row.
                controller.indexTurn(conversationID: chat, messages: messages)
                controller.indexTurn(conversationID: chat, messages: messages)
            }
        }

        let expected = chats.count * 12
        await waitForChunks(controller, expected: expected)
        #expect(controller.stats.chunks == expected)
    }

    @Test func clearAllLeavesNothingBehindUnderLoad() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        for round in 0..<3 {
            for index in 0..<80 {
                controller.indexTurn(
                    conversationID: UUID(),
                    messages: [
                        ChatMessage(
                            role: .user, text: "Вопрос \(round)-\(index)"),
                        ChatMessage(
                            role: .assistant, text: "Ответ \(round)-\(index)"),
                    ])
            }
            await controller.clearAll()
            // Give the cancelled tasks time to unwind: anything still writing
            // would reappear in the counters below.
            try? await Task.sleep(for: .milliseconds(250))
            await controller.refreshStats()
            #expect(controller.stats.total == 0)
            #expect(controller.stats.chunks == 0)
            #expect(controller.stats.pendingJobs == 0)
        }
    }

    @Test func concurrentIdenticalMemoriesAreStoredOnce() async throws {
        let (controller, directory) = try makeController()
        defer { try? FileManager.default.removeItem(at: directory) }

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<30 {
                group.addTask { @MainActor in
                    _ = await controller.rememberExplicit(
                        "Пользователь предпочитает краткие ответы",
                        conversationID: nil,
                        messageID: nil)
                }
            }
        }

        #expect(controller.stats.active == 1)
    }
}

/// Minimal engine for controller tests: no model, no completions.
private final class StressEngine: InferenceEngineProtocol {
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
