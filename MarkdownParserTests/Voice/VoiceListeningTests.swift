import Foundation
import Testing

@testable import LamoMLX

struct VoiceTurnDetectorTests {
    /// Feeds `seconds` of steady sound in chunks of 100 ms.
    private func feed(
        _ detector: inout VoiceTurnDetector, _ level: Float, for seconds: Double,
        speech: Float?
    ) -> [VoiceTurnDetector.Event] {
        (0..<Int((seconds / 0.1).rounded())).flatMap { _ in
            detector.add(frames: [Float](repeating: level, count: 5), speech: speech)
        }
    }

    @Test func aPhraseStartsPausesAndEnds() {
        var detector = VoiceTurnDetector()
        #expect(feed(&detector, 0.001, for: 1, speech: 0).isEmpty)
        let start = feed(&detector, 0.05, for: 1, speech: 0.9)
        #expect(start == [.sound, .started])
        let pause = feed(&detector, 0.001, for: 0.5, speech: 0.1)
        #expect(pause == [.paused])
        let end = feed(&detector, 0.001, for: 0.6, speech: 0.1)
        #expect(end == [.ended])
        #expect(!detector.isSpeaking)
    }

    @Test func aPauseInsideAPhraseDoesNotEndIt() {
        var detector = VoiceTurnDetector()
        _ = feed(&detector, 0.05, for: 0.5, speech: 0.9)
        #expect(feed(&detector, 0.001, for: 0.5, speech: 0.1) == [.paused])
        #expect(feed(&detector, 0.05, for: 0.5, speech: 0.9) == [.resumed])
        #expect(detector.isSpeaking)
    }

    @Test func theListenerDecidesHowLongToWait() {
        var detector = VoiceTurnDetector()
        detector.endSilence = 1.7
        _ = feed(&detector, 0.05, for: 0.5, speech: 0.9)
        #expect(feed(&detector, 0.001, for: 1.5, speech: 0.1) == [.paused])
        #expect(feed(&detector, 0.001, for: 0.3, speech: 0.1) == [.ended])
    }

    @Test func aKnockIsNotSpeech() {
        var detector = VoiceTurnDetector()
        detector.isOverPlayback = true
        #expect(feed(&detector, 0.4, for: 0.2, speech: 0.1).isEmpty)
        #expect(feed(&detector, 0.001, for: 1, speech: 0.05).isEmpty)
    }

    @Test func aDoubtfulSoundIsTakenBack() {
        var detector = VoiceTurnDetector()
        #expect(feed(&detector, 0.05, for: 0.2, speech: 0.45) == [.sound])
        #expect(feed(&detector, 0.001, for: 0.6, speech: 0.05) == [.falseAlarm])
    }

    @Test func aQuietVoiceIsHeard() {
        var detector = VoiceTurnDetector()
        _ = feed(&detector, 0.001, for: 1, speech: 0)
        #expect(feed(&detector, 0.008, for: 0.5, speech: 0.9).contains(.started))
    }

    @Test func aNoisyRoomDoesNotKeepThePhraseOpen() {
        var detector = VoiceTurnDetector()
        #expect(feed(&detector, 0.02, for: 3, speech: 0.05).isEmpty)
        #expect(feed(&detector, 0.1, for: 1, speech: 0.9).contains(.started))
        let after = feed(&detector, 0.02, for: 1.2, speech: 0.05)
        #expect(after == [.paused, .ended])
    }

    @Test func loudnessAloneStillFindsAPhrase() {
        var detector = VoiceTurnDetector()
        _ = feed(&detector, 0.001, for: 1, speech: nil)
        #expect(feed(&detector, 0.05, for: 0.5, speech: nil).contains(.started))
        #expect(feed(&detector, 0.001, for: 1.2, speech: nil) == [.paused, .ended])
    }
}

struct VoiceEndpointTests {
    @Test func aFinishedQuestionIsAnsweredSooner() {
        let question = VoiceEndpoint.silence(after: "Сколько варить яйца?")
        let unmarked = VoiceEndpoint.silence(after: "Сколько минут варить яйцо")
        let statement = VoiceEndpoint.silence(after: "Мне нужен совет")
        let broken = VoiceEndpoint.silence(after: "Расскажи мне про")
        #expect(question == unmarked)
        #expect(question < statement)
        #expect(statement < broken)
    }

    @Test(arguments: ["Расскажи мне про.", "Я думаю, что", "Во-первых,", "Tell me about", "Ну"])
    func brokenPhrases(_ text: String) {
        #expect(VoiceEndpoint.isUnfinished(text))
    }

    @Test(arguments: ["Расскажи про Байкал.", "Как дела?", "О чём?", "Thanks.", ""])
    func wholePhrases(_ text: String) {
        #expect(!VoiceEndpoint.isUnfinished(text))
    }

    @Test func patienceChangesTheWait() {
        let text = "Мне нужен совет"
        let waits = VoiceEndpoint.Patience.allCases.map {
            VoiceEndpoint.silence(after: text, patience: $0)
        }
        #expect(waits == waits.sorted())
        #expect(Set(waits).count == waits.count)
    }

    @Test func partsBecomeOnePhrase() {
        #expect(
            VoiceTranscript.join(["Расскажи мне про.", "озеро Байкал."])
                == "Расскажи мне про озеро Байкал.")
        #expect(VoiceTranscript.join(["Подожди . ", "", " Сколько лап?"]) == "Подожди. Сколько лап?")
        #expect(VoiceTranscript.join([]) == "")
    }

    @Test(arguments: ["Угу.", "Да, да.", "", "Ага, понятно", "Okay"])
    func nods(_ text: String) {
        #expect(VoiceInterruption.classify(text) == .nod)
    }

    @Test(arguments: ["Стоп.", "Всё, хватит!", "Хватит, спасибо", "Stop please"])
    func stops(_ text: String) {
        #expect(VoiceInterruption.classify(text) == .stop)
    }

    @Test(arguments: ["А сколько лап у паука?", "Да нет, я про другое", "Стоп, а почему синее?"])
    func questions(_ text: String) {
        #expect(VoiceInterruption.classify(text) == .question)
    }
}

/// The real loop over a microphone made of prepared chunks.
struct VoiceListenerTests {
    /// 100 ms of a steady tone.
    private func sound(_ level: Float) -> VoicePCMChunk {
        VoicePCMChunk(samples: [Float](repeating: level, count: 1_600), rms: level)
    }

    /// Plays chunks to a listener and returns its events up to the last `end`.
    private func listen(
        to levels: [(Float, Int)], transcriber: ScriptedTranscriber, ends: Int = 1,
        setUp: (VoiceListener) -> Void = { _ in }
    ) async -> [VoiceListener.Event] {
        let audio = FakeVoiceAudio()
        let listener = VoiceListener(audio: audio)
        setUp(listener)
        let (stream, signal) = AsyncStream.makeStream(of: VoiceListener.Event.self)
        listener.onEvent = { signal.yield($0) }
        listener.start(transcriber: transcriber, activity: LoudnessActivity())
        for (level, count) in levels {
            for _ in 0..<count { audio.deliver(sound(level)) }
        }
        var events: [VoiceListener.Event] = []
        var left = ends
        for await event in stream {
            if case .partial = event { continue }
            events.append(event)
            if case .ended = event { left -= 1 }
            if case .failed = event { left = 0 }
            if left == 0 { break }
        }
        listener.stop()
        return events
    }

    @Test func aPhraseWithAPauseIsOneQuestion() async {
        let transcriber = ScriptedTranscriber(["Расскажи про.", "Байкал."])
        let events = await listen(
            to: [(0.001, 5), (0.05, 8), (0.001, 8), (0.05, 8), (0.001, 25)],
            transcriber: transcriber)
        #expect(
            events == [
                .sound, .started, .paused("Расскажи про."), .resumed,
                .paused("Расскажи про Байкал."), .ended("Расскажи про Байкал."),
            ])
    }

    @Test func aWordTooShortForRecognitionIsReadAgainWithTheRest() async {
        let transcriber = ScriptedTranscriber(["", "Привет! Как дела?"])
        let events = await listen(
            to: [(0.05, 4), (0.001, 5), (0.05, 8), (0.001, 25)], transcriber: transcriber)
        #expect(events.last == .ended("Привет! Как дела?"))
        let phrases = await transcriber.phraseLengths
        // The second phrase holds the first one as well.
        #expect(phrases.count == 2)
        #expect(phrases[1] > phrases[0] + 8 * 1_600)
    }

    @Test func oneFailureOnlyLosesThePhrase() async {
        let transcriber = ScriptedTranscriber([nil, "Второй вопрос."])
        let events = await listen(
            to: [(0.05, 8), (0.001, 25), (0.05, 8), (0.001, 25)], transcriber: transcriber, ends: 2)
        #expect(events.contains(.ended("")))
        #expect(events.last == .ended("Второй вопрос."))
    }

    @Test func recognitionThatNeverWorksIsReported() async {
        let transcriber = ScriptedTranscriber([nil, nil, nil])
        let events = await listen(
            to: Array(repeating: [(Float(0.05), 8), (Float(0.001), 25)], count: 3).flatMap { $0 },
            transcriber: transcriber, ends: 9)
        guard case .failed = events.last else {
            Issue.record("\(events)")
            return
        }
    }

    @Test func aMutedCallHearsNothing() async {
        let audio = FakeVoiceAudio()
        let listener = VoiceListener(audio: audio)
        var events: [VoiceListener.Event] = []
        listener.onEvent = { events.append($0) }
        listener.isDeaf = true
        let transcriber = ScriptedTranscriber(["Не для вас."])
        listener.start(transcriber: transcriber, activity: LoudnessActivity())
        for _ in 0..<30 { audio.deliver(sound(0.05)) }
        audio.endDelivery()
        for _ in 0..<200 { await Task.yield() }
        #expect(events.isEmpty)
    }
}

/// Gives prepared phrases; nil fails.
actor ScriptedTranscriber: VoiceTranscribing {
    private struct Broken: Error {}
    private var phrases: [String?]
    private var length = 0
    private(set) var phraseLengths: [Int] = []

    init(_ phrases: [String?]) { self.phrases = phrases }

    func begin() { length = 0 }
    func add(_ samples: [Float]) { length += samples.count }
    func partial() -> String { "" }
    func preview(_ samples: [Float]) -> String { "" }

    func finishPhrase() throws -> String {
        phraseLengths.append(length)
        length = 0
        guard !phrases.isEmpty, let phrase = phrases.removeFirst() else { throw Broken() }
        return phrase
    }
}

/// Everything loud is speech.
nonisolated struct LoudnessActivity: VoiceActivityDetecting {
    func probability(adding samples: [Float]) async -> Float? {
        (samples.first ?? 0) > 0.01 ? 0.95 : 0.02
    }
    func reset() async {}
}

@MainActor
final class FakeVoiceAudio: VoiceAudioIO {
    var isRunning = false
    var echoCancellationEnabled = true
    let inputLevel = VoiceLevelMeter()
    let outputLevel = VoiceLevelMeter()
    var onInterruption: ((Bool) -> Void)?
    var isDucked = false
    var allowsMicrophone = true
    private var continuation: AsyncStream<VoicePCMChunk>.Continuation?

    func requestPermission() async -> Bool { allowsMicrophone }
    func start() { isRunning = true }
    func stop() {
        isRunning = false
        endDelivery()
    }
    func deliver(_ chunk: VoicePCMChunk) { continuation?.yield(chunk) }
    func beginDelivery() -> AsyncStream<VoicePCMChunk> {
        let (stream, continuation) = AsyncStream.makeStream(of: VoicePCMChunk.self)
        self.continuation = continuation
        return stream
    }
    func endDelivery() {
        continuation?.finish()
        continuation = nil
    }
    func play(samples: [Float], sampleRate: Int) async throws {}
    func pausePlayback() {}
    func resumePlayback() {}
    func stopPlayback() {}
    func duckPlayback(_ isDucked: Bool) { self.isDucked = isDucked }
}
