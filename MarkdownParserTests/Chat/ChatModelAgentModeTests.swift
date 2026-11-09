import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct ChatModelAgentModeTests {
    @Test func flagOffKeepsTheLegacyPromptEvenInCodeMode() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let project = makeProject(html: "<h1>legacy</h1>")
        let engine = RecordingEngine(answer: "Done.")
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            agentRuntimeEnabled: false)
        model.phase = .ready
        model.agentMode = .code
        model.miniAppProject = project
        model.draft = "Update it"
        model.send()
        await model.generationTask?.value

        #expect(engine.recorder.runtime == nil)
        #expect(engine.recorder.turn?.projectContext == project.promptContext())
    }

    @Test func codeModeSendsAManifestWithoutFileContents() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = RecordingEngine(answer: "Done.")
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.miniAppProject = makeProject(html: "<h1>SECRET</h1>")
        model.draft = "Improve it"
        model.send()
        await model.generationTask?.value

        let turn = try #require(engine.recorder.turn)
        #expect(engine.recorder.runtime != nil)
        #expect(turn.projectContext?.contains("[AGENT MODE — CODE RUNTIME]") == true)
        #expect(turn.projectContext?.contains("index.html") == true)
        #expect(turn.projectContext?.contains("SECRET") == false)
    }

    @Test func aSuccessfulProjectTurnSwitchesToCodeNextTurn() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let answer = """
            ```html path="index.html"
            <h1>Hi</h1>
            ```
            """
        let engine = RecordingEngine(answer: answer)
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.draft = "Build the app"
        model.send()
        await model.generationTask?.value

        #expect(model.agentMode == .code)
        #expect(model.miniAppProject?.isRunnable == true)

        model.draft = "Change the heading"
        model.send()
        await model.generationTask?.value

        #expect(engine.recorder.runtime != nil)
    }

    @Test func aSuccessfulCodeTurnCommitsOnlyItsFiles() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = CodeWritingEngine(answer: "Done.") { runtime in
            _ = try? runtime.context.read("app.js")
            _ = try? runtime.context.patch(
                "app.js", old: "old", new: "new")
        }
        let project = makeProject(
            html: "<h1>entry</h1>",
            app: "old")
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.miniAppProject = project
        model.draft = "Rename the value"
        model.send()
        await model.generationTask?.value

        #expect(model.miniAppProject?.file(named: "app.js")?.content == "new")
        #expect(
            model.miniAppProject?.file(named: "index.html")?.content
                == "<h1>entry</h1>")
        #expect(model.agentRunNotice == nil)
        #expect(model.agentLastChanges.map(\.path) == ["app.js"])
        #expect(model.agentLastChanges.first?.status == .modified)
        #expect(model.agentLastChanges.first?.addedLines == 1)
        #expect(model.agentLastChanges.first?.removedLines == 1)

        #expect(model.agentUndo?.project == project)
        model.undoAgentChanges()
        #expect(model.miniAppProject == project)
        #expect(model.agentLastChanges.isEmpty)
        #expect(model.agentUndo == nil)
    }

    @Test func aCodeTurnWithOnlyChangesCommitsWithoutFinalText() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = CodeWritingEngine(answer: "") { runtime in
            _ = try? runtime.context.write(
                "index.html", content: "<h1>silent</h1>")
        }
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.draft = "Create an app"
        model.send()
        await model.generationTask?.value

        #expect(
            model.miniAppProject?.file(named: "index.html")?.content
                == "<h1>silent</h1>")
        #expect(model.agentLastChanges.map(\.path) == ["index.html"])
        #expect(model.agentLastChanges.first?.status == .added)
    }

    @Test func undoRemovesAProjectCreatedByTheAgent() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = CodeWritingEngine(answer: "Done.") { runtime in
            _ = try? runtime.context.write(
                "index.html", content: "<h1>new</h1>")
        }
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.draft = "Create an app"
        model.send()
        await model.generationTask?.value

        #expect(model.miniAppProject?.isRunnable == true)
        #expect(model.agentUndo?.project == nil)

        model.undoAgentChanges()
        #expect(model.miniAppProject == nil)
        #expect(model.agentUndo == nil)
    }

    @Test func theSelectedModeIsSavedWithTheChat() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let model = ChatModel(
            engine: RecordingEngine(answer: "Hello."),
            historyStore: store,
            agentRuntimeEnabled: false)
        model.phase = .ready
        model.draft = "Hi"
        model.send()
        await model.generationTask?.value

        let id = try #require(model.currentConversationID)
        // The switch is ignored while the model is busy, and settings applied
        // after the turn can still be in flight when the task returns.
        for _ in 0..<50 {
            if !model.isBusy { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        model.setAgentMode(.code)
        await model.flushHistory()
        #expect(store.load().first?.agentMode == AgentMode.code.rawValue)

        let reopened = ChatModel(
            engine: RecordingEngine(answer: "Hello."),
            historyStore: store,
            agentRuntimeEnabled: false)
        await reopened.openConversation(id)
        #expect(reopened.agentMode == .code)
    }

    @Test func manualEditsMakeConflictsAndSurvive() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let gate = Gate()
        let engine = GatedCodeEngine(answer: "Done.", gate: gate) { runtime in
            _ = try? runtime.context.read("app.js")
            _ = try? runtime.context.patch(
                "app.js", old: "old", new: "agent")
        }
        let project = makeProject(
            html: "<h1>entry</h1>",
            app: "old",
            styles: "old styles")
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.miniAppProject = project
        model.draft = "Edit the script"
        model.send()

        for _ in 0..<200 {
            if await gate.hasStarted { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(await gate.hasStarted)

        model.updateMiniAppFile(path: "app.js", content: "manual")
        model.updateMiniAppFile(path: "styles.css", content: "manual styles")
        await gate.open()
        await model.generationTask?.value

        #expect(model.miniAppProject?.file(named: "app.js")?.content == "manual")
        #expect(
            model.miniAppProject?.file(named: "styles.css")?.content
                == "manual styles")
        #expect(
            model.miniAppProject?.file(named: "index.html")?.content
                == "<h1>entry</h1>")
        #expect(model.agentRunNotice == .conflicts(["app.js"]))
        #expect(model.agentLastChanges.map(\.path) == ["app.js"])
        #expect(model.agentLastChanges.first?.status == .conflict)
    }

    @Test func aStoppedCodeTurnDiscardsStaging() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = CancellingCodeEngine()
        let project = makeProject(html: "<h1>entry</h1>")
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.miniAppProject = project
        model.draft = "Add a script"
        model.send()

        for _ in 0..<200 {
            if engine.recorder.didWrite { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(engine.recorder.didWrite)

        model.stop()
        await model.generationTask?.value

        #expect(model.miniAppProject == project)
        #expect(model.agentRunNotice == .changesDiscarded)
        #expect(model.agentLastChanges.isEmpty)
    }

    @Test func chatAnswerRevealsTheProjectWhileHtmlIsStreaming() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let gate = Gate()
        let engine = StreamingHtmlEngine(gate: gate)
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.draft = "Build a tiny app"
        model.send()

        for _ in 0..<400 {
            if await gate.hasStarted, model.agentLiveProject != nil { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(await gate.hasStarted)
        #expect(model.agentLiveProject?.isRunnable == true)
        #expect(model.miniAppProject == nil)

        await gate.open()
        await model.generationTask?.value

        #expect(model.miniAppProject?.isRunnable == true)
        #expect(model.agentLiveProject == nil)
    }

    // MARK: - Helpers

    private func makeProject(
        html: String,
        app: String? = nil,
        styles: String? = nil
    ) -> MiniAppProject {
        var files = [MiniAppFile(path: "index.html", content: html)!]
        if let app {
            files.append(MiniAppFile(path: "app.js", content: app)!)
        }
        if let styles {
            files.append(MiniAppFile(path: "styles.css", content: styles)!)
        }
        return MiniAppProject(files: files)
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXAgentModeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true)
        return url
    }
}

// MARK: - Fakes

/// Thread-safe record of the last turn the engine received.
nonisolated private final class AgentEngineRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedTurn: PromptComposition.Turn?
    private var storedRuntime: AgentRuntimeSession?
    private var wrote = false

    func record(
        turn: PromptComposition.Turn,
        runtime: AgentRuntimeSession?
    ) {
        lock.lock()
        storedTurn = turn
        storedRuntime = runtime
        lock.unlock()
    }

    var turn: PromptComposition.Turn? {
        lock.lock()
        defer { lock.unlock() }
        return storedTurn
    }

    var runtime: AgentRuntimeSession? {
        lock.lock()
        defer { lock.unlock() }
        return storedRuntime
    }

    func markWrote() {
        lock.lock()
        wrote = true
        lock.unlock()
    }

    var didWrite: Bool {
        lock.lock()
        defer { lock.unlock() }
        return wrote
    }
}

private struct RecordingEngine: InferenceEngineProtocol {
    let answer: String
    let recorder = AgentEngineRecorder()

    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {}

    func apply(
        settings: GenerationSettings,
        history: [ConversationTurn]
    ) async throws {}

    nonisolated func stream(
        prompt: String,
        images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(
            turn: PromptComposition.Turn(text: prompt),
            images: images,
            memorySearch: nil,
            runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?,
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        recorder.record(turn: turn, runtime: runtime)
        return AsyncThrowingStream { continuation in
            continuation.yield(.text(answer))
            continuation.finish()
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}

/// Keeps the stream open after the first HTML answer, so the test can observe
/// the bar state before the turn commits.
private struct StreamingHtmlEngine: InferenceEngineProtocol {
    let gate: Gate

    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {}

    func apply(
        settings: GenerationSettings,
        history: [ConversationTurn]
    ) async throws {}

    nonisolated func stream(
        prompt: String,
        images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(
            turn: PromptComposition.Turn(text: prompt),
            images: images,
            memorySearch: nil,
            runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?,
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        let first = """
            ```html path="index.html"
            <!DOCTYPE html>
            <html><body><h1>Live</h1>
            """

        return AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(.text(first))
                try? await Task.sleep(for: .milliseconds(120))
                continuation.yield(.text("\n```"))
                await gate.markStarted()
                await gate.wait()
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}

private struct CodeWritingEngine: InferenceEngineProtocol {
    let answer: String
    let action: @Sendable (AgentRuntimeSession) async -> Void
    let recorder = AgentEngineRecorder()

    init(
        answer: String,
        action: @escaping @Sendable (AgentRuntimeSession) async -> Void
    ) {
        self.answer = answer
        self.action = action
    }

    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {}

    func apply(
        settings: GenerationSettings,
        history: [ConversationTurn]
    ) async throws {}

    nonisolated func stream(
        prompt: String,
        images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(
            turn: PromptComposition.Turn(text: prompt),
            images: images,
            memorySearch: nil,
            runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?,
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        recorder.record(turn: turn, runtime: runtime)
        return AsyncThrowingStream { continuation in
            let task = Task {
                if let runtime { await action(runtime) }
                continuation.yield(.text(answer))
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}

private struct GatedCodeEngine: InferenceEngineProtocol {
    let answer: String
    let gate: Gate
    let action: @Sendable (AgentRuntimeSession) async -> Void
    let recorder = AgentEngineRecorder()

    init(
        answer: String,
        gate: Gate,
        action: @escaping @Sendable (AgentRuntimeSession) async -> Void
    ) {
        self.answer = answer
        self.gate = gate
        self.action = action
    }

    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {}

    func apply(
        settings: GenerationSettings,
        history: [ConversationTurn]
    ) async throws {}

    nonisolated func stream(
        prompt: String,
        images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(
            turn: PromptComposition.Turn(text: prompt),
            images: images,
            memorySearch: nil,
            runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?,
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        recorder.record(turn: turn, runtime: runtime)
        return AsyncThrowingStream { continuation in
            let task = Task {
                if let runtime { await action(runtime) }
                await gate.markStarted()
                await gate.wait()
                continuation.yield(.text(answer))
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}

private struct CancellingCodeEngine: InferenceEngineProtocol {
    let recorder = AgentEngineRecorder()

    func load(
        model: ModelVariant,
        settings: GenerationSettings,
        history: [ConversationTurn],
        toolsEnabled: Bool,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws {}

    func apply(
        settings: GenerationSettings,
        history: [ConversationTurn]
    ) async throws {}

    nonisolated func stream(
        prompt: String,
        images: [Data]
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        stream(
            turn: PromptComposition.Turn(text: prompt),
            images: images,
            memorySearch: nil,
            runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        memorySearch: MemorySearchProvider?,
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        recorder.record(turn: turn, runtime: runtime)
        return AsyncThrowingStream { continuation in
            let task = Task {
                if let runtime {
                    _ = try? runtime.context.write(
                        "app.js", content: "agent")
                    recorder.markWrote()
                }
                continuation.yield(.text("Partial"))
                try? await Task.sleep(for: .seconds(10))
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}

private actor Gate {
    private var started = false
    private var opened = false
    private var waiter: CheckedContinuation<Void, Never>?

    var hasStarted: Bool { started }

    func markStarted() {
        started = true
    }

    func wait() async {
        if opened {
            opened = false
            return
        }
        await withCheckedContinuation { waiter = $0 }
    }

    func open() {
        if let waiter {
            self.waiter = nil
            waiter.resume()
        } else {
            opened = true
        }
    }
}
