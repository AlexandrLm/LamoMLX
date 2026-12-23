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
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch()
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
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch()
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

    @Test func successfulAnswerCreatesAndPersistsMiniAppProject() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let answer = """
            ```html path="index.html"
            <main id="app">Hi</main>
            ```
            ```js path="app.js"
            document.querySelector("#app").textContent = "ok";
            ```
            """
        let store = ChatHistoryStore(directory: directory)
        let model = ChatModel(
            engine: ProjectAnswerEngine(answer: answer),
            historyStore: store,
            defaults: .scratch()
        )
        model.phase = .ready
        model.draft = "Сделай мини-приложение"
        model.send()
        await model.generationTask?.value

        let project = try #require(model.miniAppProject)
        #expect(project.files.map(\.path) == ["index.html", "app.js"])
        #expect(project.entryHTML?.path == "index.html")
        #expect(store.load().first?.miniApp == project)

        let html = try #require(project.file(named: "index.html"))
        model.updateMiniAppFile(path: "app.js", content: "console.log('manual')")
        await model.flushHistory()
        #expect(model.miniAppProject?.file(named: "app.js")?.content == "console.log('manual')")
        #expect(model.miniAppProject?.file(named: "index.html") == html)
        #expect(
            store.load().first?.miniApp?.file(named: "app.js")?.content
                == "console.log('manual')")
    }

    @Test func searchIndexFindsTitleAndMessageText() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let model = ChatModel(
            engine: FakeChatEngine(),
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch()
        )
        let conversation = StoredConversation(
            title: "Погода в Москве",
            messages: [
                StoredChatMessage(role: "assistant", text: "Сегодня Солнечно", reasoning: "")
            ]
        )
        model.conversations = [conversation]
        model.rebuildConversationSearchIndex()

        #expect(model.conversationIDs(matching: "москве") == [conversation.id])
        #expect(model.conversationIDs(matching: "СОЛНЕЧНО") == [conversation.id])
        #expect(model.conversationIDs(matching: "дождь").isEmpty)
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

    @Test func theTurnAfterAToolAnswerReplaysVisibleHistory() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = FakeChatEngine()
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch()
        )
        model.phase = .ready
        let activity = ToolActivity(
            id: UUID(),
            name: "web_search",
            detail: "новости",
            state: .finished
        )
        model.messages = [
            ChatMessage(role: .user, text: "Что нового?"),
            ChatMessage(
                role: .assistant,
                text: "Вот главные новости.",
                toolActivities: [activity]
            ),
        ]

        model.draft = "Жестко"
        model.send()
        await model.generationTask?.value

        #expect(engine.appliedHistory.map(\.text) == ["Что нового?", "Вот главные новости."])
    }

    @Test func cancelModelLoadRestoresPendingPromptAndResetsPhase() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let model = ChatModel(
            engine: FakeChatEngine(),
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch()
        )
        model.phase = .downloading(0.45)
        model.pendingPrompt = "Отложенный вопрос"
        model.isPreparingModel = true
        model.loadTask = Task { try? await Task.sleep(for: .seconds(60)) }

        model.cancelModelLoad()

        #expect(model.phase == .idle)
        #expect(model.pendingPrompt == nil)
        #expect(model.draft == "Отложенный вопрос")
        #expect(!model.isPreparingModel)
    }

    @Test func downloadProgressIsThrottledToOnePercentSteps() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let model = ChatModel(
            engine: FakeChatEngine(),
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch()
        )
        model.phase = .downloading(0)

        model.updateDownloadProgress(0.005)
        #expect(model.phase == .downloading(0))

        model.updateDownloadProgress(0.02)
        #expect(model.phase == .downloading(0.02))

        model.updateDownloadProgress(1.0)
        #expect(model.phase == .loading)
        #expect(model.downloadCompleted)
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
    var appliedHistory: [ConversationTurn] = []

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
        appliedHistory = history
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
