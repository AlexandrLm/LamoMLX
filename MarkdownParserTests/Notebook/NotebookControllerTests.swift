import Foundation
import Testing

@testable import LamoMLX

/// Asking, stopping and coming back, with a scripted model.
@Suite(.timeLimit(.minutes(1))) struct NotebookControllerTests {
    private struct Stage {
        let folder: URL
        let engine = NotebookEngine()
        let database: NotebookDatabase
        let services: AppServices
        let notebook: Notebook
        var controller: NotebookController { services.notebooks }

        init(sources texts: [String: String]) throws {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("controller-\(UUID().uuidString)", isDirectory: true)
            database = try NotebookDatabase(directory: folder.appendingPathComponent("Notebooks"))
            notebook = Notebook(title: "Тест")
            try database.insert(notebook)
            for (title, text) in texts.sorted(by: { $0.key < $1.key }) {
                var source = NotebookSource(
                    notebookID: notebook.id, kind: .markdown, title: title, sha256: title)
                source.status = .ready
                source.pipelineVersion = NotebookPipeline.version
                source.tokenCount = 20
                source.language = "ru"
                try database.insert(source)
                try database.replaceDocument(
                    sourceID: source.id, sourceTitle: title, pages: [],
                    blocks: [SourceBlock(kind: .paragraph, text: text)], sections: [],
                    chunks: [
                        SourceChunk(
                            ordinal: 0, sectionOrdinal: 0, kind: .text, text: text,
                            headingPath: "", pageFrom: nil, pageTo: nil, blockFrom: 0, blockTo: 1,
                            tokens: 20, boxes: [])
                    ])
            }
            let chat = ChatModel(
                engine: engine, historyStore: ChatHistoryStore(directory: folder),
                defaults: .scratch())
            services = AppServices(model: chat, notebookDatabase: database)
            chat.phase = .ready
            controller.open(notebook.id)
        }

        func ask(_ question: String) async {
            controller.draft = question
            controller.send()
            await controller.answerTask?.value
        }
    }

    private static let rent = ["Договор": "Залог составляет полторы месячные платы."]

    @Test func anAnswerIsSavedWithItsSource() async throws {
        let stage = try Stage(sources: Self.rent)
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        stage.engine.replies = [.text("Залог составляет полторы месячные платы [1].")]
        await stage.ask("Какой залог?")

        let saved = try stage.database.fetchMessages(notebookID: stage.notebook.id)
        #expect(saved.map(\.role) == [.user, .assistant])
        #expect(saved.last?.citations.first?.sourceTitle == "Договор")
        #expect(!stage.controller.isAnswering)
    }

    /// Stopped before the first word there is nothing to keep, and the user
    /// should not have to type the question again.
    @Test func aQuestionStoppedAtOnceReturnsToTheField() async throws {
        let stage = try Stage(sources: Self.rent)
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        stage.engine.replies = [.silence]
        stage.controller.draft = "Какой залог?"
        stage.controller.send()
        await stage.engine.started.wait()
        stage.controller.stop()
        await stage.controller.answerTask?.value

        #expect(stage.controller.messages.isEmpty)
        #expect(stage.controller.draft == "Какой залог?")
        #expect(try stage.database.fetchMessages(notebookID: stage.notebook.id).isEmpty)
    }

    @Test func aStoppedRetryBringsTheOldAnswerBack() async throws {
        let stage = try Stage(sources: Self.rent)
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        stage.engine.replies = [.text("Залог составляет полторы месячные платы [1]."), .silence]
        await stage.ask("Какой залог?")
        let answer = try #require(stage.controller.messages.last)

        stage.engine.started = Signal()
        stage.controller.regenerate(answer.id)
        await stage.engine.started.wait()
        stage.controller.stop()
        await stage.controller.answerTask?.value
        #expect(stage.controller.messages.last?.text == answer.text)
        #expect(stage.controller.draft.isEmpty)
        #expect(
            try stage.database.fetchMessages(notebookID: stage.notebook.id).last?.text
                == answer.text)
    }

    @Test func aFailedRetryDoesNotCostTheOldAnswer() async throws {
        let stage = try Stage(sources: Self.rent)
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        stage.engine.replies = [.text("Залог составляет полторы месячные платы [1]."), .failure]
        await stage.ask("Какой залог?")
        let answer = try #require(stage.controller.messages.last)

        stage.controller.regenerate(answer.id)
        await stage.controller.answerTask?.value
        #expect(stage.controller.messages.last?.text == answer.text)
        #expect(stage.controller.notice != nil)
        #expect(
            try stage.database.fetchMessages(notebookID: stage.notebook.id).last?.text
                == answer.text)
    }

    @Test func aQuestionLeftWithoutAnAnswerCanBeAskedAgain() async throws {
        let stage = try Stage(sources: Self.rent)
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        let question = NotebookMessage(
            notebookID: stage.notebook.id, role: .user, text: "Какой залог?")
        try stage.database.upsert(question)
        stage.controller.close()
        stage.controller.open(stage.notebook.id)

        let retry = try #require(stage.controller.messages.last)
        #expect(retry.role == .assistant)
        #expect(retry.errorMessage != nil)
        stage.engine.replies = [.text("Залог составляет полторы месячные платы [1].")]
        stage.controller.regenerate(retry.id)
        await stage.controller.answerTask?.value
        let saved = try stage.database.fetchMessages(notebookID: stage.notebook.id)
        #expect(saved.map(\.role) == [.user, .assistant])
        #expect(saved.last?.errorMessage == nil)
    }

    @Test func oneSourceCanBeAskedAlone() async throws {
        let stage = try Stage(sources: [
            "Договор": "Залог составляет полторы месячные платы.",
            "Отчёт": "Залог по кредиту компании — склад в Кондопоге.",
        ])
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        let report = try #require(stage.controller.sources.first { $0.title == "Отчёт" })
        stage.controller.selectOnly(report.id)
        stage.controller.renameSource(report.id, to: "Годовой отчёт")
        stage.engine.replies = [.text("Залог по кредиту — склад в Кондопоге [1].")]
        await stage.ask("Какой залог?")

        let prompt = stage.engine.requests.last.map { $0.instructions + $0.prompt } ?? ""
        #expect(prompt.contains("Кондопоге"))
        #expect(!prompt.contains("полторы"))
        #expect(stage.controller.messages.last?.citations.first?.sourceTitle == "Годовой отчёт")
        let stored = try stage.database.fetchSources(notebookID: stage.notebook.id)
        #expect(stored.filter(\.isSelected).map(\.title) == ["Годовой отчёт"])
    }

    /// Vectors take minutes for a long book. The words are searchable at once,
    /// and a question must not be told that nothing was found.
    @Test func aSourceIsAskedWhileItsVectorsAreBuilt() async throws {
        let stage = try Stage(sources: Self.rent)
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        stage.controller.sources[0].status = .indexing
        stage.engine.replies = [.text("Залог составляет полторы месячные платы [1].")]
        await stage.ask("Какой залог?")
        #expect(stage.controller.messages.last?.citations.count == 1)

        stage.controller.sources[0].status = .failed
        #expect(stage.controller.readySelectedSources.isEmpty)
    }

    // MARK: - Reading

    @Test func anOldCitationFindsItsPlaceByTheQuote() async throws {
        let stage = try Stage(sources: Self.rent)
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        let source = try #require(stage.controller.sources.first)
        let citation = NotebookCitation(
            number: 1, chunkID: 999, sourceID: source.id, sourceTitle: source.title, page: nil,
            headingPath: "", passage: "", quote: "Залог составляет полторы месячные платы.",
            boxes: [], support: 1)
        let text = await stage.controller.text(of: source.id, focus: .init(citation: citation))
        #expect(text.target == 0)
    }

    @Test func theDocumentOpensAtTheCitedParagraph() async throws {
        let stage = try Stage(sources: Self.rent)
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        let source = try #require(stage.controller.sources.first)
        let chunk = try #require(try stage.database.fetchChunks(sourceID: source.id).first)
        let citation = CitationVerifier.citation(
            number: 1, passage: NotebookPassage(number: 1, chunks: [chunk], score: 1),
            claims: ["Залог составляет полторы месячные платы"], support: 1)
        let text = await stage.controller.text(of: source.id, focus: .init(citation: citation))
        #expect(text.blocks.count == 1)
        #expect(text.marked == 0..<1)
        #expect(text.target == 0)
        #expect(text.quote.contains("полторы"))
    }

    /// Five thousand rows in one view would stop the screen.
    @Test func aLongTableIsShownInTheCitedParts() throws {
        let rows = (1...400).map { "| Деталь \($0) | \($0 * 3) |" }
        let table = (["| Имя | Цена |", "| --- | --- |"] + rows).joined(separator: "\n")
        let blocks = [
            SourceBlock(kind: .paragraph, text: "Склад"), SourceBlock(kind: .table, text: table),
            SourceBlock(kind: .paragraph, text: "Итог"),
        ]
        let whole = SourceSection(
            ordinal: 0, parentOrdinal: nil, title: "", level: 1, pageFrom: nil, pageTo: nil,
            blockFrom: 0, blockTo: blocks.count, summary: nil, summaryModelID: nil)
        let chunks = Chunker.chunk(blocks: blocks, sections: [whole])
        let cited = try #require(chunks.first { $0.text.contains("| Деталь 300 |") })
        let text = NotebookDocumentText(
            blocks: blocks, chunk: cited, quote: "| Деталь 300 | 900 |")
        #expect(text.blocks.count > 6)
        #expect(text.marked.count == 1)
        #expect(text.target.map { text.blocks[$0].text } == cited.text)

        let last = NotebookDocumentText(blocks: blocks, start: 2)
        #expect(last.target == last.blocks.count - 1)
    }
}

/// Something that happens once.
private final class Signal {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

private final class NotebookEngine: InferenceEngineProtocol {
    enum Reply {
        case text(String)
        /// Reads and never says a word.
        case silence
        case failure
    }

    private struct Broken: Error {}

    var replies: [Reply] = []
    var requests: [GroundedRequest] = []
    var started = Signal()

    nonisolated func stream(
        grounded request: GroundedRequest
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                requests.append(request)
                let reply = replies.isEmpty ? Reply.text("") : replies.removeFirst()
                started.open()
                switch reply {
                case .text(let text):
                    continuation.yield(.text(text))
                    continuation.finish()
                case .silence:
                    break
                case .failure:
                    continuation.finish(throwing: Broken())
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func load(
        model: ModelVariant, settings: GenerationSettings, history: [ConversationTurn],
        toolsEnabled: Bool, progress: @Sendable @escaping (Double) -> Void
    ) async throws {}
    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}
    nonisolated func stream(
        prompt: String, images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func complete(_ request: UtilityRequest) async throws -> String { "" }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
