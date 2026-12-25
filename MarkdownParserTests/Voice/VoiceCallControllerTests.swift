import Foundation
import Testing

@testable import LamoMLX

/// Calls driven by listener events, with a scripted model and a voice that
/// says a line when the test tells it to.
struct VoiceCallControllerTests {
    @MainActor
    private struct Call {
        let controller: VoiceCallController
        let engine: VoiceEngine
        let speaker = FakeVoiceSpeaker()
        let audio = FakeVoiceAudio()
        let chat: ChatModel

        init(_ answers: [VoiceEngine.Answer], preferences: VoicePreferences = VoicePreferences()) {
            engine = VoiceEngine(answers)
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("LamoMLXVoice-\(UUID().uuidString)", isDirectory: true)
            chat = ChatModel(
                engine: engine, historyStore: ChatHistoryStore(directory: folder),
                defaults: .scratch())
            chat.phase = .ready
            controller = VoiceCallController(
                chat: chat, audio: audio,
                recognizer: VoiceRecognizer(
                    transcriber: ScriptedTranscriber([]), activity: LoudnessActivity()),
                speaker: speaker, preferences: { preferences })
        }

        /// Starts the call and waits until it listens.
        func begin() async {
            controller.start()
            await controller.waitUntilPrepared()
        }

        func ask(_ text: String) async {
            controller.handle(.started)
            controller.handle(.paused(text))
            controller.handle(.ended(text))
            await controller.answerTask?.value
        }
    }

    @Test func aCallAnswersAndListensAgain() async {
        let call = Call([.text("Три минуты. Потом остудите в холодной воде.")])
        await call.begin()
        #expect(call.controller.phase == .listening)
        #expect(call.audio.isRunning)

        await call.ask("Сколько варить яйцо?")
        #expect(call.controller.phase == .thinking)
        #expect(call.controller.turns.map(\.user) == ["Сколько варить яйцо?"])
        #expect(call.controller.turns[0].heard.isEmpty)

        call.speaker.say(0)
        #expect(call.controller.phase == .speaking)
        call.speaker.finishAll()
        #expect(call.controller.phase == .listening)
        call.controller.end()
        #expect(!call.audio.isRunning)
    }

    @Test func theAnswerIsWrittenDuringThePauseAndSpokenAfterIt() async {
        let call = Call([.text("Он глубокий."), .text("Он очень глубокий и холодный.")])
        await call.begin()
        call.controller.handle(.started)
        call.controller.handle(.paused("Расскажи про Байкал"))
        await call.controller.answerTask?.value
        // Ready, but neither seen nor heard.
        #expect(call.speaker.isHeld)
        #expect(!call.speaker.lines.isEmpty)
        #expect(call.controller.turns.isEmpty)
        #expect(call.controller.phase == .listening)

        call.controller.handle(.ended("Расскажи про Байкал"))
        #expect(!call.speaker.isHeld)
        #expect(call.controller.turns.count == 1)
        #expect(call.engine.prompts == ["Расскажи про Байкал"])
        call.controller.end()
    }

    @Test func goingOnAfterThePauseThrowsTheDraftAway() async {
        let call = Call([.text("Не то."), .text("Байкал — озеро в Сибири.")])
        await call.begin()
        call.controller.handle(.started)
        call.controller.handle(.paused("Расскажи"))
        await call.controller.answerTask?.value
        call.controller.handle(.resumed)
        #expect(call.speaker.lines.isEmpty)
        call.controller.handle(.paused("Расскажи про Байкал"))
        call.controller.handle(.ended("Расскажи про Байкал"))
        await call.controller.answerTask?.value
        #expect(call.controller.turns.map(\.answer) == ["Байкал — озеро в Сибири."])
        call.controller.end()
    }

    @Test func aNodDoesNotStopTheAnswer() async {
        let call = Call([.text("Небо голубое из-за рассеяния света. Красный свет проходит дальше.")])
        await call.begin()
        await call.ask("Почему небо голубое?")
        call.speaker.say(0)

        call.controller.handle(.sound)
        #expect(call.audio.isDucked)
        call.controller.handle(.started)
        #expect(call.speaker.isPaused)
        #expect(call.controller.phase == .listening)
        call.controller.handle(.paused("Угу."))
        call.controller.handle(.ended("Угу."))
        #expect(!call.speaker.isPaused)
        #expect(!call.audio.isDucked)
        #expect(call.controller.phase == .speaking)
        #expect(call.controller.turns.count == 1)
        call.controller.end()
    }

    @Test func aQuestionOverTheAnswerReplacesIt() async {
        let call = Call([
            .text("У кошек мягкие лапы. Собаки живут стаями и любят людей."),
            .text("Восемь."),
        ])
        await call.begin()
        await call.ask("Чем кошки отличаются от собак?")
        call.speaker.say(0)
        call.controller.handle(.started)
        call.controller.handle(.paused("Сколько лап у паука?"))
        call.controller.handle(.ended("Сколько лап у паука?"))
        await call.controller.answerTask?.value

        let turns = call.controller.turns
        #expect(turns.count == 2)
        #expect(turns[0].isInterrupted)
        // The model must not remember what nobody heard.
        #expect(turns[0].answer == "У кошек мягкие лапы.")
        #expect(call.engine.requests.last?.history.last?.text == "У кошек мягкие лапы.")
        call.controller.end()
    }

    @Test func wordsBeforeTheFirstSoundContinueTheQuestion() async {
        let call = Call([.text("Какое именно?"), .text("Озеро в Сибири.")])
        await call.begin()
        await call.ask("Расскажи про озеро")
        call.controller.handle(.started)
        call.controller.handle(.paused("Байкал"))
        call.controller.handle(.ended("Байкал"))
        await call.controller.answerTask?.value
        #expect(call.controller.turns.map(\.user) == ["Расскажи про озеро Байкал"])
        call.controller.end()
    }

    @Test func stopEndsTheAnswerWithoutAQuestion() async {
        let call = Call([.text("Первая планета — Меркурий. Вторая планета — Венера.")])
        await call.begin()
        await call.ask("Перечисли планеты")
        call.speaker.say(0)
        call.controller.handle(.started)
        call.controller.handle(.ended("Стоп."))
        #expect(call.controller.phase == .listening)
        #expect(call.controller.turns.count == 1)
        #expect(call.controller.turns[0].answer == "Первая планета — Меркурий.")
        #expect(call.speaker.lines.isEmpty)
        call.controller.end()
    }

    @Test func oneFailedAnswerDoesNotEndTheCall() async {
        let call = Call([.failure, .text("Теперь получилось."), .failure, .failure])
        await call.begin()
        await call.ask("Первый вопрос")
        #expect(call.controller.phase == .listening)
        #expect(call.controller.voiceNotice != nil)
        #expect(call.controller.turns.isEmpty)

        await call.ask("Второй вопрос")
        #expect(call.controller.turns.count == 1)
        #expect(call.controller.voiceNotice == nil)
        call.speaker.finishAll()

        await call.ask("Третий вопрос")
        await call.ask("Четвёртый вопрос")
        #expect(call.controller.phase.isFailed)
        call.controller.end()
    }

    @Test func aSearchIsAnnounced() async {
        let activity = ToolActivity(
            id: UUID(), name: AgentToolName.weather.rawValue, detail: "Казань", state: .running)
        var preferences = VoicePreferences()
        preferences.language = VoiceSettingsStore.language(for: "ru")
        let call = Call(
            [.events([.tool(activity), .text("Сейчас минус пять и ясно.")])],
            preferences: preferences)
        await call.begin()
        await call.ask("Какая погода в Казани?")
        #expect(call.speaker.lines == ["Сейчас посмотрю.", "Сейчас минус пять и ясно."])
        // The announcement is not a part of the answer.
        call.speaker.say(0)
        #expect(call.controller.turns[0].heard.isEmpty)
        call.speaker.say(1)
        #expect(call.controller.turns[0].heard == "Сейчас минус пять и ясно.")
        call.controller.end()
    }

    @Test func theCallWaitsWhileThePhoneIsBusy() async {
        let call = Call([.text("Ответ на вопрос.")])
        await call.begin()
        call.audio.onInterruption?(false)
        #expect(call.controller.phase == .onHold)
        #expect(!call.audio.isRunning)
        call.audio.onInterruption?(true)
        #expect(call.controller.phase == .listening)

        // In the background nothing may bring the call back.
        call.controller.setAway(true)
        call.audio.onInterruption?(true)
        #expect(call.controller.phase == .onHold)
        call.controller.setAway(false)
        #expect(call.controller.phase == .listening)
        call.controller.end()
    }

    @Test func aCallOnHoldRemembersOnlyWhatWasHeard() async {
        let call = Call([.text("Небо голубое из-за рассеяния света. Красный свет проходит дальше.")])
        await call.begin()
        await call.ask("Почему небо голубое?")
        call.speaker.say(0)
        call.controller.setAway(true)
        #expect(call.controller.turns[0].answer == "Небо голубое из-за рассеяния света.")
        call.controller.setAway(false)
        #expect(call.controller.phase == .listening)
        call.controller.end()
    }

    @Test func aQuestionWithoutAnAnswerIsAnsweredAfterTheHold() async {
        let call = Call([.text("Первый ответ."), .text("Второй ответ.")])
        await call.begin()
        await call.ask("Почему небо голубое?")
        call.controller.setAway(true)
        #expect(call.controller.turns.isEmpty)
        call.controller.setAway(false)
        #expect(call.controller.phase == .thinking)
        await call.controller.answerTask?.value
        #expect(call.controller.turns.map(\.user) == ["Почему небо голубое?"])
        #expect(call.controller.turns[0].lines == ["Второй ответ."])
        call.controller.end()
    }

    @Test func aMutedCallHearsTheAnswerAtFullVolume() async {
        let call = Call([.text("Ответ на вопрос.")])
        await call.begin()
        await call.ask("Вопрос")
        call.speaker.say(0)
        call.controller.handle(.sound)
        #expect(call.audio.isDucked)
        call.controller.setMuted(true)
        #expect(!call.audio.isDucked)
        call.controller.end()
    }

    @Test func onlyTheNextSentenceIsShownAhead() {
        var turn = VoiceTurn(user: "Вопрос", lines: ["Первое.", "Второе.", "Третье."])
        #expect(turn.upcoming.isEmpty)
        turn.heardCount = 1
        #expect(turn.upcoming == "Второе.")
        #expect(turn.unheard == "Второе. Третье.")
    }

    @Test func aMutedCallerIsNotAsked() async {
        let call = Call([.text("Ответ.")])
        await call.begin()
        call.controller.handle(.started)
        call.controller.handle(.paused("Это не вам"))
        call.controller.setMuted(true)
        #expect(call.controller.partialUserText.isEmpty)
        #expect(call.controller.draft == nil)
        #expect(call.controller.listener.isDeaf)
        call.controller.setMuted(false)
        #expect(!call.controller.listener.isDeaf)
        call.controller.end()
    }

    @Test func aFinishedCallBecomesAChat() async {
        let call = Call([.text("Три минуты после закипания.")])
        await call.begin()
        await call.ask("Сколько варить яйцо?")
        call.speaker.say(0)
        call.speaker.finishAll()
        call.controller.setAway(true)
        call.controller.setAway(false)
        call.controller.end()

        #expect(call.chat.conversations.count == 1)
        let chat = call.chat.conversations.first
        #expect(chat?.title == "Сколько варить яйцо?")
        #expect(chat?.messages.map(\.text) == ["Сколько варить яйцо?", "Три минуты после закипания."])
        // The open chat is not the call.
        #expect(call.chat.currentConversationID == nil)
    }

    @Test func callsAreNotKeptWhenTurnedOff() async {
        var preferences = VoicePreferences()
        preferences.savesCalls = false
        let call = Call([.text("Ответ на вопрос.")], preferences: preferences)
        await call.begin()
        await call.ask("Вопрос")
        call.controller.end()
        #expect(call.chat.conversations.isEmpty)
    }

    @Test func withoutAMicrophoneTheCallSaysWhy() async {
        let call = Call([])
        call.audio.allowsMicrophone = false
        await call.begin()
        #expect(call.controller.phase.isFailed)
        call.controller.end()
    }
}

@MainActor
private final class FakeVoiceSpeaker: VoiceSpeaking {
    var notice: String?
    var onLineStarted: (Int) -> Void = { _ in }
    var persona = VoicePersona.standard
    var speed = 1.0
    private(set) var lines: [String] = []
    private(set) var isHeld = false
    private(set) var isPaused = false
    private var completion: (() -> Void)?

    func prepare(
        language: String, progress: @escaping @MainActor (Double) -> Void
    ) async throws {}
    func begin(isHeld: Bool) {
        stop()
        self.isHeld = isHeld
    }
    func releaseAnswer() { isHeld = false }
    func enqueue(_ text: String, language: String) { lines.append(text) }
    func finish(completion: @escaping () -> Void) { self.completion = completion }
    func pause() { isPaused = true }
    func resume() { isPaused = false }
    func stop() {
        lines = []
        completion = nil
        isPaused = false
    }
    func unload() {}

    func say(_ line: Int) { onLineStarted(line) }
    func finishAll() {
        let completion = completion
        self.completion = nil
        completion?()
    }
}

nonisolated private final class VoiceEngine: InferenceEngineProtocol, @unchecked Sendable {
    enum Answer {
        case text(String)
        case events([InferenceEvent])
        case failure
    }

    private struct Broken: Error {}
    private let lock = NSLock()
    private var answers: [Answer]
    private var received: [VoiceRequest] = []

    init(_ answers: [Answer]) { self.answers = answers }

    var requests: [VoiceRequest] { lock.withLock { received } }
    var prompts: [String] { requests.map(\.prompt) }

    func stream(voice request: VoiceRequest) -> AsyncThrowingStream<InferenceEvent, Error> {
        let answer: Answer = lock.withLock {
            received.append(request)
            return answers.isEmpty ? .failure : answers.removeFirst()
        }
        return AsyncThrowingStream { continuation in
            switch answer {
            case .text(let text):
                for word in text.split(separator: " ", omittingEmptySubsequences: false) {
                    continuation.yield(.text(word + " "))
                }
                continuation.finish()
            case .events(let events):
                events.forEach { continuation.yield($0) }
                continuation.finish()
            case .failure:
                continuation.finish(throwing: Broken())
            }
        }
    }

    func stream(prompt: String, images: [Data]) -> AsyncThrowingStream<InferenceEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func load(
        model: ModelVariant, settings: GenerationSettings, history: [ConversationTurn],
        toolsEnabled: Bool, progress: @Sendable @escaping (Double) -> Void
    ) async throws {}
    func apply(settings: GenerationSettings, history: [ConversationTurn]) async throws {}
    func complete(prompt: String, maxTokens: Int) async throws -> String { "" }
    func clear() async {}
    func unload() async {}
    func runSmokeTest() async {}
}
