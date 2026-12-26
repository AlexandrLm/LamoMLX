import Foundation
import Synchronization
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
            defaults: .scratch(),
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

    @Test func codeModeSendsTheProject() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = RecordingEngine(answer: "Done.")
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch(),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.miniAppProject = makeProject(html: "<h1>Hello</h1>")
        model.draft = "Improve it"
        model.send()
        await model.generationTask?.value

        let turn = try #require(engine.recorder.turn)
        #expect(engine.recorder.runtime != nil)
        #expect(turn.projectContext?.contains("[AGENT MODE — CODE RUNTIME]") == true)
        #expect(turn.projectContext?.contains("[FILE index.html]\n<h1>Hello</h1>") == true)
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
            defaults: .scratch(),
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
            defaults: .scratch(),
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

        #expect(model.agentUndo?.result.baseline["app.js"] == "old")
        #expect(model.messages.last?.fileChanges == model.agentLastChanges)
        model.undoAgentChanges()
        #expect(model.miniAppProject == project)
        #expect(model.messages.last?.fileChanges.isEmpty == true)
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
            defaults: .scratch(),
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
            defaults: .scratch(),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.draft = "Create an app"
        model.send()
        await model.generationTask?.value

        #expect(model.miniAppProject?.isRunnable == true)
        #expect(model.agentUndo?.result.baseline.isEmpty == true)

        model.undoAgentChanges()
        #expect(model.miniAppProject == nil)
        #expect(model.agentUndo == nil)
    }

    /// What an entry consists of is asked before the page is written.
    @Test(arguments: [("День, урок", ["День", "Урок"]), ("", [])])
    func aNewAppStartsFromAFilledSample(answer: String, words: [String]) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var engine = CodeWritingEngine(answer: "Готово.") { _ in }
        engine.completion = answer
        let model = makeModel(engine, directory: directory, project: nil)
        model.draft = "Расписание уроков"
        model.send()
        await model.generationTask?.value

        let context = try #require(engine.recorder.turn?.projectContext)
        #expect(context.contains("const fields = ['День', 'Урок'];") == !words.isEmpty)
        #expect(context.contains("`const fields` must change") == words.isEmpty)
        #expect(engine.recorder.runtime?.sampleWords == words)
    }

    /// The person hears about it instead of finding a trip where calories
    /// should be.
    @Test(arguments: [("Калькулятор калорий", true), ("Калькулятор поездки", false)])
    func aSampleGivenBackIsSaid(request: String, isSample: Bool) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sample = try #require(AgentRecipe.form.page(inRussian: true))
        let engine = CodeWritingEngine(answer: "Готово.") { runtime in
            _ = try? runtime.context.write("index.html", content: sample)
        }
        let model = makeModel(engine, directory: directory, project: nil)
        model.draft = request
        model.send()
        await model.generationTask?.value

        #expect(model.miniAppProject?.isRunnable == true)
        #expect((model.agentRunNotice == .sampleLeft) == isSample)
    }

    @Test func theSelectedModeIsSavedWithTheChat() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ChatHistoryStore(directory: directory)
        let model = ChatModel(
            engine: RecordingEngine(answer: "Hello."),
            historyStore: store,
            defaults: .scratch(),
            agentRuntimeEnabled: false)
        model.phase = .ready
        model.draft = "Hi"
        model.send()
        await model.generationTask?.value

        let id = try #require(model.currentConversationID)
        // The switch is ignored while the model is busy, and settings applied
        // after the turn can still be in flight when the task returns.
        while let task = model.settingsApplyTask { await task.value }
        #expect(!model.isBusy)
        model.setAgentMode(.code)
        await model.flushHistory()
        #expect(store.load().first?.agentMode == AgentMode.code.rawValue)

        let reopened = ChatModel(
            engine: RecordingEngine(answer: "Hello."),
            historyStore: store,
            defaults: .scratch(),
            agentRuntimeEnabled: false)
        await reopened.openConversation(id)
        #expect(reopened.agentMode == .code)
    }

    /// Code repeats itself, so a penalty for repetition spoils it. The stored
    /// settings stay as the person left them.
    @Test func codeModeSamplesWithItsOwnSettings() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = ChatModel(
            engine: RecordingEngine(answer: "Done."),
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch(),
            agentRuntimeEnabled: true)
        model.settings.repetitionPenalty = 1.1
        model.settings.temperature = 1

        #expect(model.sessionSettings(model.settings).repetitionPenalty == 1.1)
        model.agentMode = .code
        let code = model.sessionSettings(model.settings)
        #expect(code.repetitionPenalty == 1 && code.temperature < 1)
        #expect(model.settings.repetitionPenalty == 1.1)

        // A new app is written at once; a finished one is thought about.
        #expect(!code.thinkingEnabled && model.settings.thinkingEnabled)
        model.miniAppProject = MiniAppProject(
            files: [MiniAppFile(path: "index.html", content: "<p>x</p>")!])
        #expect(model.sessionSettings(model.settings).thinkingEnabled)
    }

    /// Nobody has to know that there is a mode for apps.
    @Test(arguments: [("Сделай игру змейка", AgentMode.code), ("Расскажи про змей", .chat)])
    func aRequestForAnAppTurnsTheModeOn(prompt: String, mode: AgentMode) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = ChatModel(
            engine: RecordingEngine(answer: "Done."),
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch(),
            agentRuntimeEnabled: true)
        await model.load()
        model.draft = prompt
        model.send()
        #expect(model.agentMode == mode)
        await model.generationTask?.value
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
            defaults: .scratch(),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.miniAppProject = project
        model.draft = "Edit the script"
        model.send()

        await gate.waitUntilStarted()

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

    @Test func aStoppedCodeTurnKeepsItsFilesAside() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = CancellingCodeEngine()
        let project = makeProject(html: "<h1>entry</h1>")
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch(),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.miniAppProject = project
        model.draft = "Add a script"
        model.send()

        await engine.written.waitUntilStarted()

        model.stop()
        await model.generationTask?.value

        #expect(model.miniAppProject == project)
        #expect(model.agentPending?.reason == .stopped)
        #expect(model.agentLastChanges.map(\.path) == ["app.js"])

        model.applyPendingEdits()
        #expect(model.agentPending == nil)
        #expect(model.miniAppProject?.file(named: "app.js")?.content == "agent")
        #expect(model.messages.last?.fileChanges.map(\.path) == ["app.js"])
        model.undoAgentChanges()
        #expect(model.miniAppProject == project)
    }

    @Test func aFailedTurnGoesOnFromItsFiles() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = SequenceEngine([
            .init(fails: true) { runtime in
                _ = try? runtime.context.write("app.js", content: "first")
            },
            .init(answer: "Done.") { runtime in
                #expect(runtime.context.snapshot()["app.js"] == "first")
                _ = try? runtime.context.write("styles.css", content: "second")
            },
        ])
        let model = makeModel(engine, directory: directory, project: makeProject(html: "<h1></h1>"))
        model.draft = "Add two files"
        model.send()
        await model.generationTask?.value

        let answerID = try #require(model.messages.last?.id)
        #expect(model.agentPending?.reason == .failed)
        #expect(model.miniAppProject?.files.count == 1)
        #expect(model.canContinueAgentTurn(answerID))

        model.continueAgentTurn(answerID)
        await model.generationTask?.value

        #expect(model.messages.count == 2)
        #expect(model.messages.last?.id == answerID)
        #expect(model.messages.last?.errorMessage == nil)
        #expect(model.agentPending == nil)
        #expect(model.miniAppProject?.files.map(\.path) == ["index.html", "styles.css", "app.js"])
        #expect(engine.recorder.turn?.projectContext?.contains("- Changed app.js") == true)

        // One turn for the person: one step back undoes both runs.
        model.undoAgentChanges()
        #expect(model.miniAppProject?.files.map(\.path) == ["index.html"])
    }

    @Test func unfinishedEditsAndUndoSurviveARestart() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = SequenceEngine([
            .init(answer: "Done.") { runtime in
                _ = try? runtime.context.write("app.js", content: "first")
            },
            .init(fails: true) { runtime in
                _ = try? runtime.context.write("styles.css", content: "second")
            },
        ])
        let model = makeModel(engine, directory: directory, project: makeProject(html: "<h1></h1>"))
        for prompt in ["One", "Two"] {
            model.draft = prompt
            model.send()
            await model.generationTask?.value
        }
        let id = try #require(model.currentConversationID)
        await model.flushHistory()

        let reopened = makeModel(engine, directory: directory, project: nil)
        await reopened.openConversation(id)

        #expect(reopened.agentPending == model.agentPending)
        #expect(reopened.agentPending?.result.changed == ["styles.css": "second"])
        #expect(reopened.agentLastChanges.map(\.path) == ["styles.css"])
        #expect(reopened.messages[1].fileChanges.map(\.path) == ["app.js"])

        while let task = reopened.settingsApplyTask { await task.value }
        reopened.discardPendingEdits()
        #expect(reopened.agentPending == nil)
        reopened.undoAgentChanges()
        #expect(reopened.miniAppProject?.files.map(\.path) == ["index.html"])
    }

    @Test func aRetryStartsFromTheFilesBeforeTheAnswer() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = SequenceEngine([
            .init(answer: "Done.") { runtime in
                _ = try? runtime.context.read("app.js")
                _ = try? runtime.context.patch("app.js", old: "old", new: "first")
            },
            .init(answer: "Done.") { runtime in
                #expect(runtime.context.snapshot()["app.js"] == "old")
                _ = try? runtime.context.read("app.js")
                _ = try? runtime.context.patch("app.js", old: "old", new: "second")
            },
        ])
        let model = makeModel(
            engine, directory: directory, project: makeProject(html: "<h1></h1>", app: "old"))
        model.draft = "Rename it"
        model.send()
        await model.generationTask?.value
        #expect(model.miniAppProject?.file(named: "app.js")?.content == "first")

        model.retry(try #require(model.messages.last?.id))
        await model.generationTask?.value
        #expect(model.miniAppProject?.file(named: "app.js")?.content == "second")
        model.undoAgentChanges()
        #expect(model.miniAppProject?.file(named: "app.js")?.content == "old")
    }

    @Test func undoKeepsWhatWasEditedByHandSince() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = SequenceEngine([
            .init(answer: "Done.") { runtime in
                _ = try? runtime.context.write("app.js", content: "agent")
                _ = try? runtime.context.write("styles.css", content: "agent")
            }
        ])
        let model = makeModel(engine, directory: directory, project: makeProject(html: "<h1></h1>"))
        model.draft = "Add files"
        model.send()
        await model.generationTask?.value

        model.updateMiniAppFile(path: "app.js", content: "mine")
        model.undoAgentChanges()
        #expect(model.miniAppProject?.files.map(\.path) == ["index.html", "app.js"])
        #expect(model.miniAppProject?.file(named: "app.js")?.content == "mine")
        #expect(model.agentRunNotice == .editsKept(["app.js"]))
    }

    @Test func filesPrintedInsteadOfWrittenAreSaved() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = SequenceEngine([
            .init(answer: "Here it is:\n```html\n<html><body>new</body></html>\n```") { _ in }
        ])
        let model = makeModel(engine, directory: directory, project: makeProject(html: "<h1></h1>"))
        model.draft = "Redo the page"
        model.send()
        await model.generationTask?.value

        #expect(model.miniAppProject?.entryHTML?.content.contains("new") == true)
        #expect(model.messages.last?.fileChanges.map(\.path) == ["index.html"])
    }

    @Test func anExampleInAChatDoesNotReplaceThePage() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = SequenceEngine([
            .init(answer: "For example:\n```html\n<html><body>new</body></html>\n```") { _ in }
        ])
        let project = makeProject(html: "<h1></h1>")
        let model = makeModel(engine, directory: directory, project: project)
        model.agentMode = .chat
        model.draft = "What does a page look like?"
        model.send()
        await model.generationTask?.value

        #expect(model.miniAppProject == project)
        #expect(model.agentMode == .chat)
    }

    @Test func anErrorOfTheAppIsSentToTheAgent() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let engine = SequenceEngine([.init(answer: "Fixed.") { _ in }])
        let model = makeModel(engine, directory: directory, project: makeProject(html: "<h1></h1>"))
        model.agentMode = .chat
        model.askToFix("x is not defined (app.js)")
        await model.generationTask?.value

        #expect(model.agentMode == .code)
        #expect(model.messages.first?.text.contains("x is not defined (app.js)") == true)

        // Unsent text stays in the composer.
        model.draft = "My idea"
        while let task = model.settingsApplyTask { await task.value }
        model.askToFix("y")
        #expect(!model.isGenerating)
        #expect(model.draft.hasPrefix("My idea"))
    }

    @Test func oldFilesAreLeftOutOfTheHistory() {
        let code = (1...12).map { "line \($0)" }.joined(separator: "\n")
        let text = "Done.\n```js path=\"app.js\"\n\(code)\n```\nRun `a`:\n```sh\nls\n```"
        #expect(
            AgentTranscript.withoutFiles(text)
                == "Done.\n[code omitted: see the project files]\nRun `a`:\n```sh\nls\n```")
    }

    /// «The button is added» without a call before it teaches a small model
    /// to answer the next request the same way.
    @Test func finishedWorkIsAListAndNotAConversation() {
        let change = AgentFileChange(
            path: "index.html", addedLines: 1, removedLines: 0, status: .added)
        let transcript = [
            ChatMessage(role: .user, text: "Make a\ncounter"),
            ChatMessage(role: .assistant, text: "Done.", fileChanges: [change]),
            ChatMessage(role: .user, text: "How does it count?"),
            ChatMessage(role: .assistant, text: "By one."),
        ]
        #expect(
            AgentTranscript.withoutDoneWork(transcript).map(\.text)
                == ["How does it count?", "By one."])
        #expect(AgentTranscript.doneRequests(in: transcript) == ["Make a counter"])

        let project = makeProject(html: "<h1></h1>")
        let prompt = AgentPromptBuilder().context(
            for: AgentWorkspace(project: project), earlier: ["Make a counter"],
            request: "Add a button", contextTokens: 8_192)
        #expect(prompt.contains("DONE BEFORE]\n- Make a counter\n"))
    }

    @Test func chatAnswerRevealsTheProjectWhileHtmlIsStreaming() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let gate = Gate()
        let engine = StreamingHtmlEngine(gate: gate)
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch(),
            agentRuntimeEnabled: true)
        model.phase = .ready
        // Not an app by its words, or the agent would take the request.
        model.draft = "Show me a page in HTML"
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

    @Test(arguments: [("\n\n\n", ""), ("\n\nГотово.", "Готово.")])
    func blankLinesAroundCallsAreNotAnAnswer(raw: String, shown: String) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = SequenceEngine([
            .init(answer: raw) { runtime in
                _ = try? runtime.context.write("app.js", content: "x")
            }
        ])
        let model = makeModel(engine, directory: directory, project: makeProject(html: "<h1></h1>"))
        model.draft = "Добавь файл"
        model.send()
        await model.generationTask?.value

        #expect(model.messages.last?.text == shown)
        #expect(model.messages.last?.fileChanges.map(\.path) == ["app.js"])
    }

    /// The working version stays until the person decides.
    @Test func editsThatBreakAWorkingAppAreNotAppliedByThemselves() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = SequenceEngine([
            .init(answer: "Done.") { runtime in
                _ = try? runtime.context.write("app.js", content: "missing.start();")
                runtime.context.markAppAsBroken()
            }
        ])
        let model = makeModel(engine, directory: directory, project: makeProject(html: "<h1></h1>"))
        model.draft = "Add a file"
        model.send()
        await model.generationTask?.value

        #expect(model.agentPending?.reason == .broken)
        #expect(model.miniAppProject?.files.count == 1)
        model.applyPendingEdits()
        #expect(model.miniAppProject?.files.count == 2)
    }

    private func makeModel(
        _ engine: any InferenceEngineProtocol, directory: URL, project: MiniAppProject?
    ) -> ChatModel {
        let model = ChatModel(
            engine: engine,
            historyStore: ChatHistoryStore(directory: directory),
            defaults: .scratch(),
            agentRuntimeEnabled: true)
        model.phase = .ready
        model.agentMode = .code
        model.miniAppProject = project
        return model
    }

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
            runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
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
            runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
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
    /// The reply to a short question outside the turn.
    var completion = ""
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
            runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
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

    func complete(prompt: String, maxTokens: Int) async throws -> String { completion }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}

/// Answers every turn with the next step of a script.
private final class SequenceEngine: InferenceEngineProtocol {
    struct Step: Sendable {
        var answer = ""
        var fails = false
        let action: @Sendable (AgentRuntimeSession) async -> Void

        init(
            answer: String = "", fails: Bool = false,
            action: @escaping @Sendable (AgentRuntimeSession) async -> Void
        ) {
            self.answer = answer
            self.fails = fails
            self.action = action
        }
    }

    let steps: Mutex<[Step]>
    let recorder = AgentEngineRecorder()

    init(_ steps: [Step]) {
        self.steps = Mutex(steps)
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
        stream(turn: PromptComposition.Turn(text: prompt), images: images, runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        recorder.record(turn: turn, runtime: runtime)
        let step = steps.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        return AsyncThrowingStream { continuation in
            let task = Task {
                if let step, let runtime { await step.action(runtime) }
                if step?.fails == true {
                    continuation.finish(throwing: InferenceError.insufficientMemory)
                } else {
                    continuation.yield(.text(step?.answer ?? ""))
                    continuation.finish()
                }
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
            runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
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
    let written = Gate()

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
            runtime: nil)
    }

    nonisolated func stream(
        turn: PromptComposition.Turn,
        images: [Data],
        runtime: AgentRuntimeSession?
    ) -> AsyncThrowingStream<InferenceEvent, Error> {
        recorder.record(turn: turn, runtime: runtime)
        return AsyncThrowingStream { continuation in
            let task = Task {
                if let runtime {
                    _ = try? runtime.context.write(
                        "app.js", content: "agent")
                    await written.markStarted()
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
    private var startWaiters: [CheckedContinuation<Void, Never>] = []

    var hasStarted: Bool { started }

    func markStarted() {
        started = true
        startWaiters.forEach { $0.resume() }
        startWaiters = []
    }

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { startWaiters.append($0) }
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
