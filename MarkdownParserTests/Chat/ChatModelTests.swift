import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct ChatModelTests {
    @Test func newChatKeepsQueuedPromptAndDraft() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let model = ChatModel(
            engine: FakeChatEngine(),
            historyStore: ChatHistoryStore(directory: directory)
        )
        model.phase = .failed("нет сети")
        model.pendingPrompt = "Отложенный вопрос"
        model.draft = "Черновик"

        await model.startNewChat()

        #expect(model.pendingPrompt == nil)
        #expect(model.draft.contains("Черновик"))
        #expect(model.draft.contains("Отложенный вопрос"))
        #expect(model.phase == .idle)
    }

    @Test func failedContextRestoreKeepsPreviousChat() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = FakeChatEngine()
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory)
        )
        let oldID = UUID()
        model.phase = .ready
        model.currentConversationID = oldID
        model.messages = [ChatMessage(role: .user, text: "Старый вопрос")]

        let newID = UUID()
        model.conversations = [
            StoredConversation(
                id: newID,
                title: "Новый",
                messages: [StoredChatMessage(role: "user", text: "Новый вопрос", reasoning: "")]
            )
        ]
        engine.applyError = InferenceError.notLoaded

        await model.openConversation(newID)

        #expect(model.currentConversationID == oldID)
        #expect(model.messages.first?.text == "Старый вопрос")
        #expect(model.sessionErrorMessage != nil)
    }

    @Test func conversationTurnsCarryAssistantSources() {
        let activity = ToolActivity(
            id: UUID(),
            name: "web_search",
            detail: "запрос",
            state: .finished,
            sources: [
                ToolSource(title: "Один", url: "https://example.com/one"),
                ToolSource(title: "Дубль", url: "https://example.com/one"),
            ]
        )
        let turns = ChatModel.conversationTurns(from: [
            ChatMessage(role: .user, text: "Вопрос"),
            ChatMessage(
                role: .assistant,
                text: "Ответ",
                toolActivities: [activity]
            ),
        ])

        #expect(turns.count == 2)
        #expect(turns.last?.sources.count == 1)
        #expect(turns.last?.sources.first?.title == "Один")
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXChatTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

@MainActor
private final class FakeChatEngine: InferenceEngineProtocol {
    var applyError: Error?

    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        progress(1)
    }

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {
        if let applyError { throw applyError }
    }

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.text("Ответ"))
            continuation.finish()
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }

    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
