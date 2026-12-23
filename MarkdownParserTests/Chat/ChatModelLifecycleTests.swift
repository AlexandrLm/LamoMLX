import Foundation
import Testing

@testable import LamoMLX

/// Loads that overlap, chats that are left half-typed and answers that the
/// background cut short.
@MainActor
struct ChatModelLifecycleTests {
    // MARK: - Loading

    @Test func aCancelledLoadGivesItsWeightsBackBeforeTheNextOne() async throws {
        let engine = StepEngine()
        let model = try makeModel(engine)

        let first = Task { await model.load() }
        await engine.loadStarted(1)
        model.cancelModelLoad()
        #expect(model.phase == .idle)

        let second = Task { await model.load() }
        // The first load finishes only now, with its weights in memory.
        engine.finishLoad(1)
        await engine.loadStarted(2)
        #expect(engine.log.first == "load 1")
        #expect(engine.log.dropLast().last == "unload")
        #expect(engine.log.last == "load 2")

        engine.finishLoad(2)
        await first.value
        await second.value
        #expect(model.phase == .ready)
        #expect(engine.isLoaded)
    }

    @Test func aStaleLoadDoesNotReportItsFailure() async throws {
        let engine = StepEngine()
        let model = try makeModel(engine)

        let first = Task { await model.load() }
        await engine.loadStarted(1)
        model.cancelModelLoad()
        engine.finishLoad(1, error: InferenceError.notLoaded)
        await first.value

        #expect(model.phase == .idle)
    }

    // MARK: - Drafts

    @Test func everyChatKeepsItsOwnDraft() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = ChatModel(
            engine: StepEngine(), historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch())
        let first = StoredConversation(title: "Первый", messages: [message("Раз")])
        let second = StoredConversation(title: "Второй", messages: [message("Два")])
        model.conversations = [first, second]

        model.draft = "Для нового"
        await model.openConversation(first.id)
        #expect(model.draft.isEmpty)
        model.draft = "Для первого"
        await model.openConversation(second.id)
        #expect(model.draft.isEmpty)
        await model.openConversation(first.id)
        #expect(model.draft == "Для первого")
        await model.startNewChat()
        #expect(model.draft == "Для нового")
        await model.flushHistory()

        // A relaunch brings the drafts back.
        let reopened = ChatModel(
            engine: StepEngine(), historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch())
        #expect(reopened.draft == "Для нового")
        #expect(reopened.drafts[first.id.uuidString]?.text == "Для первого")
    }

    @Test func sendingTheFirstMessageForgetsTheNewChatDraft() async throws {
        let engine = StepEngine()
        let model = try makeModel(engine)
        model.phase = .ready

        model.draft = "Вопрос"
        model.send()
        await model.generationTask?.value
        await model.startNewChat()

        #expect(model.draft.isEmpty)
        #expect(model.drafts.isEmpty)
    }

    @Test func leavingAnEditKeepsTheTextTypedBeforeIt() async throws {
        let model = try makeModel(StepEngine())
        let first = StoredConversation(title: "Первый", messages: [message("Раз")])
        let second = StoredConversation(title: "Второй", messages: [message("Два")])
        model.conversations = [first, second]
        model.phase = .ready
        await model.openConversation(first.id)

        model.draft = "Черновик"
        model.beginEditing(try #require(model.messages.first).id)
        #expect(model.draft == "Раз")
        await model.openConversation(second.id)
        await model.openConversation(first.id)

        #expect(model.draft == "Черновик")
        #expect(model.editingMessageID == nil)
    }

    // MARK: - Background

    @Test func anInterruptedAnswerStaysAndCanBeContinued() async throws {
        let engine = StepEngine()
        engine.streamError = GPUWorkInterrupted()
        let model = try makeModel(engine)
        model.phase = .ready

        model.draft = "Вопрос"
        model.send()
        await model.generationTask?.value

        let answer = try #require(model.messages.last)
        #expect(answer.role == .assistant)
        #expect(answer.text == "Начало")
        #expect(answer.stopReason == .interrupted)
        #expect(answer.errorMessage == nil)
        #expect(model.canContinue(answer.id))
    }

    @Test func pinnedChatsSurviveARelaunch() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ChatHistoryStore(directory: directory)
        let chat = StoredConversation(title: "Важный", messages: [message("Раз")])
        try store.upsert([chat])

        let model = ChatModel(engine: StepEngine(), historyStore: store, defaults: .scratch())
        model.setPinned(chat.id, true)
        await model.flushHistory()

        #expect(ChatHistoryStore(directory: directory).load().first?.isPinned == true)
    }

    // MARK: - Helpers

    private func message(_ text: String) -> StoredChatMessage {
        StoredChatMessage(role: "user", text: text, reasoning: "")
    }

    private func makeModel(_ engine: StepEngine) throws -> ChatModel {
        ChatModel(
            engine: engine, historyStore: ChatHistoryStore(directory: try makeDirectory()),
            defaults: .scratch())
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXLifecycle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// An engine whose loads finish when the test says so.
@MainActor
private final class StepEngine: InferenceEngineProtocol {
    private(set) var log: [String] = []
    private(set) var isLoaded = false
    var streamError: (any Error)?
    private var loads = 0
    private var startWaiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var running: [Int: CheckedContinuation<Void, any Error>] = [:]

    func loadStarted(_ number: Int) async {
        guard running[number] == nil else { return }
        await withCheckedContinuation { startWaiters[number] = $0 }
    }

    func finishLoad(_ number: Int, error: (any Error)? = nil) {
        guard let continuation = running.removeValue(forKey: number) else { return }
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }

    func load(
        model: ModelVariant, settings: GenerationSettings, history: [ConversationTurn],
        toolsEnabled: Bool, progress: @Sendable @escaping (Double) -> Void
    ) async throws {
        loads += 1
        let number = loads
        log.append("load \(number)")
        try await withCheckedThrowingContinuation { continuation in
            running[number] = continuation
            startWaiters.removeValue(forKey: number)?.resume()
        }
        isLoaded = true
    }

    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}

    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in
            Task { @MainActor in
                continuation.yield(.text("Начало"))
                continuation.finish(throwing: self.streamError)
            }
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func clear() async {}
    func unload() async {
        log.append("unload")
        isLoaded = false
    }
    func runSmokeTest() async {}
}
