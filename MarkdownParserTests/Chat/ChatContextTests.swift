import Foundation
import Testing

@testable import LamoMLX

struct ChatContextPlannerTests {
    @Test func nothingChangesWhileTheTurnFits() {
        let start = ChatContextPlanner.compactionStart(
            tokens: [500, 500, 500, 500],
            isUser: [true, false, true, false],
            start: 0, fixedTokens: 300, incomingTokens: 100, reserve: 1_000, window: 8_192)
        #expect(start == nil)
    }

    @Test func compactionDropsWholeTurnsAndStopsAtAUserMessage() throws {
        // 10 turns of 800 tokens: 8 000 plus the new prompt overflow 8K.
        let tokens = Array(repeating: 800, count: 10)
        let isUser = (0..<10).map { $0 % 2 == 0 }
        let start = ChatContextPlanner.compactionStart(
            tokens: tokens, isUser: isUser, start: 0,
            fixedTokens: 300, incomingTokens: 200, reserve: 1_000, window: 8_192)
        let index = try #require(start)
        #expect(isUser[index])
        #expect(index > 0)
        // What is left fits the target share.
        let kept = tokens[index...].reduce(0, +)
        #expect(
            Double(300 + ChatContextPlanner.summaryReserveTokens + kept + 200 + 1_000)
                <= 8_192 * ChatContextPlanner.targetShare)
    }

    @Test func aHugeNewPromptDropsEverythingEarlier() {
        let start = ChatContextPlanner.compactionStart(
            tokens: [400, 400], isUser: [true, false], start: 0,
            fixedTokens: 200, incomingTokens: 7_000, reserve: 1_000, window: 8_192)
        #expect(start == 2)
    }

    @Test func compactionNeverMovesTheBoundaryBack() {
        let tokens = Array(repeating: 900, count: 12)
        let isUser = (0..<12).map { $0 % 2 == 0 }
        let start = ChatContextPlanner.compactionStart(
            tokens: tokens, isUser: isUser, start: 6,
            fixedTokens: 300, incomingTokens: 200, reserve: 2_000, window: 8_192)
        // Six kept turns (5 400) plus the rest overflow; the new start is later.
        #expect((start ?? 0) > 6)
    }

    @Test func answerReserveIsCappedByTheWindow() {
        #expect(ChatContextPlanner.answerReserve(maxTokens: 8_192, window: 8_192) == 2_730)
        #expect(ChatContextPlanner.answerReserve(maxTokens: 600, window: 32_768) == 600)
    }

    @Test func calibrationIsClamped() {
        #expect(ChatContextPlanner.calibration(actual: 1_000, estimated: 1_000) == 1)
        #expect(ChatContextPlanner.calibration(actual: 10_000, estimated: 1_000) == 1.8)
        #expect(ChatContextPlanner.calibration(actual: 100, estimated: 1_000) == 0.6)
        #expect(ChatContextPlanner.calibration(actual: 0, estimated: 1_000) == 1)
    }

    @Test func attachmentsAndImagesCount() {
        let plain = ChatMessage(role: .user, text: String(repeating: "а", count: 300))
        let withImage = ChatMessage(
            role: .user, text: plain.text,
            attachments: [.image(ChatImage(data: Data([0xFF, 0xD8])))])
        #expect(
            ChatContextPlanner.estimatedTokens(for: withImage)
                >= ChatContextPlanner.estimatedTokens(for: plain)
                    + PromptComposition.tokensPerImage)
    }

    @Test func summaryPromptKeepsTheLatestDroppedTurns() {
        let old = ChatMessage(role: .user, text: "СТАРТ " + String(repeating: "x", count: 800))
        let filler = (0..<20).map {
            ChatMessage(role: $0 % 2 == 0 ? .user : .assistant, text: String(repeating: "y", count: 800))
        }
        let last = ChatMessage(role: .assistant, text: "ФИНИШ")
        let prompt = ChatContextPlanner.summaryPrompt(
            previous: "Пользователь пишет бота.", dropped: [old] + filler + [last])
        #expect(prompt.contains("Пользователь пишет бота."))
        #expect(prompt.contains("Assistant: ФИНИШ"))
        #expect(!prompt.contains("СТАРТ"))
    }

    @Test func summaryGoesAfterTheUsersInstructions() {
        let text = ChatContextPlanner.instructions(systemPrompt: "Будь краток.", summary: "Обсуждали Swift.")
        #expect(text.hasPrefix("Будь краток."))
        #expect(text.hasSuffix("Обсуждали Swift."))
        #expect(ChatContextPlanner.instructions(systemPrompt: " ", summary: "Суть.").hasSuffix("Суть."))
        #expect(ChatContextPlanner.instructions(systemPrompt: "Промпт", summary: nil) == "Промпт")
    }

    @Test func cleanedTitleDropsWrappers() {
        #expect(ChatContextPlanner.cleanedTitle("«Погода в Казани».\nлишнее") == "Погода в Казани")
        #expect(ChatContextPlanner.cleanedTitle("Title: Swift actors") == "Swift actors")
        #expect(ChatContextPlanner.cleanedTitle("**Рецепт борща**") == "Рецепт борща")
        #expect(ChatContextPlanner.cleanedTitle("") == nil)
        #expect(ChatContextPlanner.cleanedTitle(String(repeating: "a", count: 90)) == nil)
    }

    @Test func cleanedSummaryRejectsEmptyOutput() {
        #expect(ChatContextPlanner.cleanedSummary("ok") == nil)
        #expect(
            ChatContextPlanner.cleanedSummary("Summary: Пользователь выбирает ноутбук до 100 тысяч.")
                == "Пользователь выбирает ноутбук до 100 тысяч.")
    }

    @Test func summaryAfterAStrayThinkTagWins() {
        #expect(
            ChatContextPlanner.cleanedSummary(
                "Черновик мысли о разговоре.</think>Пользователь Аркадий пишет приложение на Swift.")
                == "Пользователь Аркадий пишет приложение на Swift.")
    }

    @Test func aCutRepeatAfterTheTagLosesToTheFullDraft() {
        #expect(
            ChatContextPlanner.settledText("Полный пересказ.</think>Полный пере")
                == "Полный пересказ.")
        #expect(ChatContextPlanner.settledText("черновик</think>Ответ.") == "Ответ.")
        #expect(ChatContextPlanner.cleanedTitle("Погода</think>Погода в Казани") == "Погода в Казани")
    }

    @Test func strayThinkTagMovesTheDraftIntoReasoning() {
        var message = ChatMessage(role: .assistant, text: "Думаю вслух.</think>Ответ.")
        ChatModel.moveStrayReasoning(in: &message)
        #expect(message.text == "Ответ.")
        #expect(message.reasoning == "Думаю вслух.")
        #expect(message.textCharacterCount == 6)

        var trailing = ChatMessage(role: .assistant, text: "Только ответ.</think>")
        ChatModel.moveStrayReasoning(in: &trailing)
        #expect(trailing.text == "Только ответ.")
        #expect(trailing.reasoning.isEmpty)
    }

    @Test func summaryLanguageFollowsTheUser() {
        #expect(ChatContextPlanner.isMostlyCyrillic("Привет, как настроить actor в Swift?"))
        #expect(!ChatContextPlanner.isMostlyCyrillic("How do I set up an actor?"))
        let prompt = ChatContextPlanner.summaryPrompt(
            previous: nil, dropped: [ChatMessage(role: .user, text: "Меня зовут Аркадий")])
        #expect(prompt.contains("Write it in Russian"))
        #expect(prompt.hasSuffix("Output only the summary."))
    }

    @Test func dateLineIsEnglish() {
        let line = PromptComposition.dateLine(Date(timeIntervalSince1970: 1_797_638_400))
        #expect(line.hasPrefix("Current date: "))
        #expect(line.contains("December 2026"))
    }
}

@MainActor
struct ChatConversationFlowTests {
    @Test func editingReplacesTheMessageAndEverythingAfter() async throws {
        let (model, engine, directory) = try makeModel()
        defer { try? FileManager.default.removeItem(at: directory) }

        model.draft = "Первый"
        model.send()
        await model.generationTask?.value
        model.draft = "Второй"
        model.send()
        await model.generationTask?.value
        #expect(model.messages.count == 4)

        let first = model.messages[0].id
        model.draft = "черновик"
        model.beginEditing(first)
        #expect(model.draft == "Первый")
        model.cancelEditing()
        #expect(model.draft == "черновик")
        #expect(model.editingMessageID == nil)

        model.beginEditing(first)
        model.draft = "Первый, исправленный"
        model.send()
        await model.generationTask?.value

        #expect(model.messages.map(\.text) == ["Первый, исправленный", "Ответ"])
        // The session was rebuilt from what was left: nothing before the edit.
        #expect(engine.appliedHistory.isEmpty)
        #expect(model.editingMessageID == nil)
    }

    @Test func continuationAppendsToTheCutAnswer() async throws {
        let (model, engine, directory) = try makeModel()
        defer { try? FileManager.default.removeItem(at: directory) }

        engine.stopReason = .length
        model.draft = "Длинный вопрос"
        model.send()
        await model.generationTask?.value
        let answer = try #require(model.messages.last)
        #expect(model.canContinue(answer.id))

        engine.stopReason = .stop
        engine.reply = " — продолжение"
        model.continueAnswer(answer.id)
        await model.generationTask?.value

        #expect(model.messages.count == 2)
        #expect(model.messages.last?.text == "Ответ — продолжение")
        #expect(model.messages.last?.stopReason == .stop)
        #expect(engine.lastPrompt?.contains("Continue your previous answer") == true)
        // The cut answer was the last replayed turn.
        #expect(engine.appliedHistory.last?.text == "Ответ")
        #expect(!model.canContinue(answer.id))
    }

    /// The speed of an answer used to live only as long as the open chat.
    @Test func metricsSurviveReopeningTheChat() async throws {
        let (model, _, directory) = try makeModel()
        defer { try? FileManager.default.removeItem(at: directory) }

        model.draft = "Вопрос"
        model.send()
        await model.generationTask?.value
        let metrics = try #require(model.messages.last?.metrics)
        #expect(metrics.modelID == model.variant.id)
        #expect(metrics.generatedTokens == 5)
        #expect(metrics.firstOutputSeconds != nil)
        #expect(!metrics.isEstimated)
        #expect(model.answerMeter == nil)

        let id = try #require(model.conversations.first?.id)
        await model.flushHistory()
        await model.startNewChat()
        #expect(model.messages.isEmpty)
        await model.openConversation(id)
        #expect(model.messages.last?.metrics == metrics)
    }

    @Test func aContinuedAnswerKeepsOneCount() async throws {
        let (model, engine, directory) = try makeModel()
        defer { try? FileManager.default.removeItem(at: directory) }

        engine.stopReason = .length
        model.draft = "Длинный вопрос"
        model.send()
        await model.generationTask?.value
        engine.stopReason = .stop
        model.continueAnswer(try #require(model.messages.last?.id))
        await model.generationTask?.value

        #expect(model.messages.last?.metrics?.generatedTokens == 10)
        #expect(model.messages.last?.metrics?.steps == 2)
    }

    /// Looking at a chat saved before the metrics must not move it to the top.
    @Test func openingAnOldChatIsNotAChange() async throws {
        let (first, _, directory) = try makeModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = StoredConversation(
            title: "Старый", updatedAt: Date(timeIntervalSinceReferenceDate: 1_000),
            messages: [
                StoredChatMessage(role: "user", text: "Вопрос", reasoning: ""),
                StoredChatMessage(
                    role: "assistant", text: "Ответ", reasoning: "", generatedTokens: 42),
            ])
        try ChatHistoryStore(directory: directory).upsert([old])
        _ = first
        let model = ChatModel(
            engine: ScriptedChatEngine(), historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch())
        model.phase = .ready

        await model.openConversation(old.id)
        #expect(model.messages.last?.metrics?.generatedTokens == 42)
        #expect(model.messages.last?.metrics?.tokensPerSecond == nil)
        await model.flushHistory()
        #expect(model.conversations.first == old)
    }

    @Test func longChatIsCompactedIntoASummary() async throws {
        let (model, engine, directory) = try makeModel()
        defer { try? FileManager.default.removeItem(at: directory) }

        var settings = model.settings
        settings.contextTokens = 8_192
        settings.maxTokens = 1_024
        model.settings = settings
        let long = String(repeating: "слово ", count: 390)  // ≈ 900 tokens
        model.messages = (0..<12).map {
            ChatMessage(role: $0 % 2 == 0 ? .user : .assistant, text: long)
        }
        engine.completion = "Пользователь обсуждал длинные тексты и просил их сократить."

        model.draft = "Новый вопрос"
        model.send()
        await model.generationTask?.value

        let boundary = try #require(model.contextStartID)
        let index = try #require(model.messages.firstIndex { $0.id == boundary })
        #expect(index > 0)
        #expect(model.messages[index].role == .user)
        #expect(model.contextSummary == engine.completion)
        #expect(engine.appliedSettings?.systemPrompt.contains(engine.completion) == true)
        // Only turns from the boundary on were replayed.
        #expect(engine.appliedHistory.count == model.messages.count - 2 - index)
        #expect(model.summarizedMessageCount == index)

        // The boundary survives reopening the chat.
        await model.flushHistory()
        let stored = try #require(model.conversations.first)
        #expect(stored.contextStartID == boundary)
        #expect(stored.contextSummary == engine.completion)
    }

    @Test func modelTitleReplacesTheProvisionalOne() async throws {
        let (model, engine, directory) = try makeModel()
        defer { try? FileManager.default.removeItem(at: directory) }

        engine.completion = "«Погода на выходные»"
        model.draft = "какая погода будет в субботу и воскресенье в казани?"
        model.send()
        await model.generationTask?.value
        await model.titleTask?.value

        let conversation = try #require(model.conversations.first)
        #expect(conversation.title == "Погода на выходные")
        #expect(conversation.titleIsProvisional == false)

        model.renameConversation(conversation.id, to: "  Мой чат ")
        #expect(model.conversations.first?.title == "Мой чат")
    }

    @Test func exportListsTurnsAndSources() {
        let conversation = StoredConversation(
            title: "Тест",
            messages: [
                StoredChatMessage(role: "user", text: "Вопрос", reasoning: ""),
                StoredChatMessage(
                    role: "assistant", text: "Ответ", reasoning: "скрыто",
                    toolActivities: [
                        ToolActivity(
                            id: UUID(), name: "web_search", detail: "", state: .finished,
                            sources: [ToolSource(title: "Пример", url: "https://example.com")])
                    ]),
            ])
        let text = ChatExport.markdown(conversation)
        #expect(text.hasPrefix("# Тест"))
        #expect(text.contains("Вопрос"))
        #expect(text.contains("- [Пример](https://example.com)"))
        #expect(!text.contains("скрыто"))
        #expect(ChatExport.fileName(for: StoredConversation(title: "a/b: c")) == "a b  c.md")
    }

    private func makeModel() throws -> (ChatModel, ScriptedChatEngine, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chat-context-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let engine = ScriptedChatEngine()
        let model = ChatModel(engine: engine, historyStore: ChatHistoryStore(directory: directory), defaults: .scratch())
        model.phase = .ready
        return (model, engine, directory)
    }
}

private final class ScriptedChatEngine: InferenceEngineProtocol, @unchecked Sendable {
    var reply = "Ответ"
    var stopReason: InferenceInfo.StopReason = .stop
    var completion = ""
    var appliedHistory: [ConversationTurn] = []
    var appliedSettings: GenerationSettings?
    var lastPrompt: String?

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
        appliedSettings = settings
        appliedHistory = history
    }

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        let reply = MainActor.assumeIsolated { self.reply }
        let stopReason = MainActor.assumeIsolated { self.stopReason }
        MainActor.assumeIsolated { self.lastPrompt = prompt }
        return AsyncThrowingStream { continuation in
            continuation.yield(.text(reply))
            continuation.yield(
                .info(InferenceInfo(tokensPerSecond: 10, generatedTokens: 5, stopReason: stopReason)))
            continuation.finish()
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { completion }

    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
