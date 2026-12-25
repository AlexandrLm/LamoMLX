import CoreML
import FluidAudio
import Foundation

/// Holds a whole voice call with the real models and without a sound: the
/// caller is synthesized, the microphone and the speaker are simulated in
/// real time. Prints what was heard, what was answered and how long the
/// caller waited. DEBUG only.
///
///     LAMOMLX_VOICE_ONLY=1,4 LAMOMLX_VOICE_TOOLS=1 LamoMLX.app/Contents/MacOS/LamoMLX --voice-smoke-test
enum VoiceCallSmokeTest {
    #if DEBUG
        /// One thing the caller does.
        enum Step {
            /// Speaks as soon as the call listens.
            case say(String, level: Float = 0.06)
            /// Silence inside a phrase.
            case pause(Double)
            /// Speaks over the answer this long after it started.
            case interrupt(String, after: Double)
            /// A short loud noise over the answer.
            case knock(after: Double)
            /// Steady noise in the room from here on.
            case noise(Float)
        }

        struct Scene {
            let title: String
            let steps: [Step]
            /// Words that must appear in what was heard.
            var heard: [String] = []
            /// How many questions the call should count.
            var turns = 1
            /// The last answer has to be spoken to its end.
            var isAnsweredInFull = true
            /// The last sound is a question, so its answer can be timed.
            var isTimed = true
            /// Runs only with `LAMOMLX_VOICE_TOOLS=1`: it goes to the network.
            var needsTools = false
        }

        static let scenes: [Scene] = [
            Scene(
                title: "Простой вопрос", steps: [.say("Привет! Сколько минут варить яйцо всмятку?")],
                heard: ["яйц", "варить"]),
            Scene(
                title: "Второй вопрос подряд", steps: [.say("А вкрутую?")], heard: ["вкрутую"]),
            Scene(
                title: "Пауза посреди фразы",
                steps: [.say("Расскажи мне, пожалуйста, про"), .pause(1.1), .say("озеро Байкал.")],
                heard: ["расскажи", "байкал"]),
            Scene(
                title: "Перебивание",
                steps: [
                    .say("Чем кошки отличаются от собак?"),
                    .interrupt("Подожди. Лучше скажи, сколько лап у паука?", after: 1.2),
                ], heard: ["паук"], turns: 2),
            Scene(
                title: "Стук во время ответа",
                steps: [.say("Назови три самые большие планеты."), .knock(after: 1.0)],
                heard: ["планет"], isTimed: false),
            Scene(
                title: "Поддакивание",
                steps: [
                    .say("Объясни, почему небо голубое."), .interrupt("Угу.", after: 1.0),
                ], heard: ["небо"], isTimed: false),
            Scene(
                title: "Тихий голос", steps: [.say("Какая столица у Франции?", level: 0.009)],
                heard: ["столиц", "франц"]),
            Scene(
                title: "Шумная комната",
                steps: [.noise(0.022), .say("Сколько дней в високосном году?", level: 0.1)],
                heard: ["дней", "год"]),
            Scene(title: "Одно слово", steps: [.say("Привет!")], heard: ["привет"]),
            Scene(
                title: "Погода", steps: [.say("Какая сейчас погода в Казани?")],
                heard: ["погода", "казан"], needsTools: true),
        ]

        static func run() async {
            setvbuf(stdout, nil, _IONBF, 0)
            let environment = ProcessInfo.processInfo.environment
            if environment["LAMOMLX_VOICE_DOWNLOAD"] == "1" { await download() }
            if let text = environment["LAMOMLX_VOICE_SAY"] {
                await repeatAloud(text.split(separator: "|").map(String.init))
                exit(0)
            }
            let missing = VoiceModel.allCases.filter { !$0.isDownloaded }.map(\.title)
            guard missing.isEmpty else {
                print("VOICE FAILED: not downloaded: \(missing.joined(separator: ", "))")
                exit(2)
            }
            guard ModelCatalog.variants.contains(where: { ModelLibrary.isCached($0) }) else {
                print("VOICE FAILED: no chat model on this Mac")
                exit(2)
            }
            let only = environment["LAMOMLX_VOICE_ONLY"]?.split(separator: ",").compactMap { Int($0) }
            let usesTools = environment["LAMOMLX_VOICE_TOOLS"] == "1"
            do {
                let caller = try await Caller()
                let audio = SimulatedVoiceAudio()
                let services = AppServices.isolated()
                services.model.setNetworkToolsEnabled(usesTools)
                let call = VoiceCallController(
                    chat: services.model, audio: audio,
                    preferences: {
                        var preferences = VoicePreferences()
                        preferences.language = VoiceSettingsStore.language(for: "ru")
                        preferences.savesCalls = false
                        return preferences
                    })
                let started = Date()
                call.start()
                try await wait(120) { call.phase == .listening || call.phase.isFailed }
                guard call.phase == .listening else {
                    print("VOICE FAILED: \(call.phase)")
                    exit(1)
                }
                print(String(format: "ready in %.1fs", Date().timeIntervalSince(started)))

                var failures = 0
                var waits: [Double] = []
                for (index, scene) in scenes.enumerated()
                where (only?.contains(index + 1) ?? true) && (usesTools || !scene.needsTools) {
                    let result = try await play(scene, call: call, audio: audio, caller: caller)
                    if let seconds = result.wait { waits.append(seconds) }
                    if !result.problems.isEmpty { failures += 1 }
                    print("\n\(index + 1). \(scene.title): \(result.problems.isEmpty ? "OK" : "FAILED")")
                    for line in result.log { print("   " + line) }
                    for problem in result.problems { print("   ! " + problem) }
                }
                call.end()
                let average = waits.reduce(0, +) / Double(max(1, waits.count))
                print(
                    String(
                        format: "\nVOICE %@: %d failed, average wait %.2fs", failures == 0 ? "OK" : "DONE",
                        failures, average))
                exit(failures == 0 ? 0 : 1)
            } catch {
                print("VOICE FAILED: \(error)")
                exit(1)
            }
        }

        /// Speaks each line and prints what recognition makes of it: shows how
        /// numbers and signs are read without listening.
        private static func repeatAloud(_ lines: [String]) async {
            let environment = ProcessInfo.processInfo.environment
            let code = environment["LAMOMLX_VOICE_LANGUAGE"] ?? "ru"
            do {
                let recognizer = VoiceRecognizer()
                try await recognizer.prepare(languageCode: code) { _ in }
                let speaker = VoiceSpeaker(audio: SimulatedVoiceAudio())
                if let speed = environment["LAMOMLX_VOICE_SPEED"].flatMap(Double.init) {
                    speaker.speed = speed
                }
                try await speaker.prepare(language: code) { _ in }
                for line in lines {
                    let spoken = VoiceSpeechText.spoken(line, language: code)
                    let started = Date()
                    let sound = try await speaker.synthesize(spoken, language: code) ?? []
                    let seconds = Date().timeIntervalSince(started)
                    let samples = try AudioConverter().resample(sound, from: 44_100)
                    let heard = try await recognizer.transcriber?.preview(samples) ?? ""
                    print(
                        String(
                            format: "%@\n   = %@\n   → %@ (%.1f s of sound in %.2f s)", line, spoken,
                            heard, Double(sound.count) / 44_100, seconds))
                }
            } catch {
                print("VOICE FAILED: \(error)")
            }
        }

        /// The app's own downloader puts the files where a call looks for them.
        private static func download() async {
            var shown = -1
            let report: @MainActor (Double) -> Void = { fraction in
                let percent = Int(fraction * 100)
                guard percent / 10 != shown / 10 || shown < 0 else { return }
                shown = percent
                print("  \(percent)%")
            }
            do {
                print("speech recognition")
                try await VoiceRecognizer().prepare(languageCode: "ru", progress: report)
                shown = -1
                print("voice")
                let speaker = VoiceSpeaker(audio: SimulatedVoiceAudio())
                try await speaker.prepare(language: "ru", progress: report)
                if let notice = speaker.notice { print(notice) }
            } catch {
                print("DOWNLOAD FAILED: \(error)")
            }
        }

        private struct Outcome {
            var log: [String] = []
            var problems: [String] = []
            /// From the caller's last word to the first sound of the answer.
            var wait: Double?
        }

        private static func play(
            _ scene: Scene, call: VoiceCallController, audio: SimulatedVoiceAudio, caller: Caller
        ) async throws -> Outcome {
            var outcome = Outcome()
            let turnsBefore = call.turns.count
            let playedBefore = audio.playbacks.count
            for step in scene.steps {
                switch step {
                case .say(let text, let level):
                    audio.speak(try await caller.speech(text, level: level))
                    try await wait(30) { !audio.isCallerSpeaking }
                case .pause(let seconds):
                    try await Task.sleep(for: .seconds(seconds))
                case .noise(let level):
                    audio.noise = level
                    try await Task.sleep(for: .seconds(2))
                case .interrupt(let text, let delay):
                    let speech = try await caller.speech(text, level: 0.06)
                    try await wait(30) { audio.isPlaying }
                    try await Task.sleep(for: .seconds(delay))
                    audio.speak(speech)
                    try await wait(30) { !audio.isCallerSpeaking }
                case .knock(let delay):
                    try await wait(30) { audio.isPlaying }
                    try await Task.sleep(for: .seconds(delay))
                    audio.speak(Caller.knock())
                }
            }
            let silentSince = audio.callerStoppedAt ?? Date()
            var askedAt: Date?
            // The answer is over when the call has listened in peace for a while.
            var quietSince: Date?
            let limit = Date().addingTimeInterval(45)
            while Date() < limit {
                try await Task.sleep(for: .milliseconds(20))
                if askedAt == nil, call.turns.count - turnsBefore >= scene.turns { askedAt = Date() }
                let isQuiet = call.phase == .listening && !audio.isPlaying
                quietSince = isQuiet ? (quietSince ?? Date()) : nil
                if let quietSince, Date().timeIntervalSince(quietSince) > 2.5 { break }
            }
            if call.phase != .listening { outcome.problems.append("stuck in \(call.phase)") }
            audio.noise = SimulatedVoiceAudio.quietRoom

            let turns = Array(call.turns.dropFirst(turnsBefore))
            for turn in turns {
                outcome.log.append("caller: \(turn.user)")
                outcome.log.append("answer: \(turn.answer)")
                for activity in turn.activities {
                    outcome.log.append("tool: \(activity.name) \(activity.detail), \(activity.state)")
                }
            }
            let played = audio.playbacks.dropFirst(playedBefore)
            if !scene.isTimed {
                // Nothing was asked last.
            } else if let first = played.first(where: { $0.start > silentSince }) {
                let seconds = first.start.timeIntervalSince(silentSince)
                outcome.wait = seconds
                let noticed = askedAt.map { max(0, $0.timeIntervalSince(silentSince)) } ?? 0
                outcome.log.append(
                    String(format: "wait %.2fs, the end noticed after %.2fs", seconds, noticed))
            } else {
                outcome.problems.append("no answer")
            }
            let heard = turns.map(\.user).joined(separator: " ").lowercased()
            let lost = scene.heard.filter { !heard.contains($0) }
            if !lost.isEmpty { outcome.problems.append("not heard: \(lost.joined(separator: ", "))") }
            if turns.count != scene.turns {
                outcome.problems.append("\(turns.count) turns instead of \(scene.turns)")
            }
            if scene.isAnsweredInFull, let last = played.last, !last.finished {
                outcome.problems.append("the answer was cut off")
            }
            return outcome
        }

        private static func wait(
            _ seconds: Double, until condition: @MainActor () -> Bool
        ) async throws {
            let limit = Date().addingTimeInterval(seconds)
            while !condition() {
                guard Date() < limit else { return }
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        /// Another voice than the one that answers.
        private struct Caller {
            let manager: Supertonic3Manager
            let style: Supertonic3VoiceStyle

            init() async throws {
                let root = VoiceTTSAssets.modelsRoot
                style = try await Supertonic3ResourceDownloader.loadVoiceStyle(.m1, directory: root)
                manager = Supertonic3Manager(
                    directory: root, computeUnits: .cpuAndNeuralEngine,
                    vectorEstimator: VoiceTTSAssets.vectorEstimator)
                try await manager.initialize()
            }

            /// 16 kHz speech without the silence around it.
            func speech(_ text: String, level: Float) async throws -> [Float] {
                let sound = try await manager.synthesize(
                    text: text, language: "ru", style: style, speed: 1)
                let samples = try AudioConverter().resample(sound.samples, from: 44_100)
                let loud: Float = 0.01
                guard let first = samples.firstIndex(where: { abs($0) > loud }),
                    let last = samples.lastIndex(where: { abs($0) > loud })
                else { return samples }
                let cut = Array(samples[first...last])
                let rms = (cut.reduce(0) { $0 + $1 * $1 } / Float(cut.count)).squareRoot()
                return cut.map { $0 * level / max(rms, 1e-6) }
            }

            /// A cup put on the table: loud, and over in 250 ms.
            static func knock() -> [Float] {
                (0..<4_000).map { Float.random(in: -0.5...0.5) * exp(-Float($0) / 900) }
            }
        }
    #else
        static func run() async {}
    #endif
}

#if DEBUG
    /// A room without a microphone and a speaker. Time is real, so waits
    /// measured here are the ones a caller would feel.
    final class SimulatedVoiceAudio: VoiceAudioIO {
        struct Playback {
            let start: Date
            var finished = false
        }

        let inputLevel = VoiceLevelMeter()
        let outputLevel = VoiceLevelMeter()
        var onInterruption: ((Bool) -> Void)?

        static let quietRoom: Float = 0.0012
        /// What is left of the model's own voice after echo cancellation.
        private static let echo: Float = 0.03
        private static let chunk = 1_600

        var noise = quietRoom
        private(set) var isRunning = false
        private(set) var echoCancellationEnabled = true
        private(set) var playbacks: [Playback] = []
        private var isPaused = false
        private var remaining = 0.0
        private var isDucked = false
        /// Sound comes out of the speaker right now.
        var isPlaying: Bool { remaining > 0 && !isPaused }
        private(set) var callerStoppedAt: Date?

        private var speech: [Float] = []
        private var echoLevel: Float = 0
        private var continuation: AsyncStream<VoicePCMChunk>.Continuation?
        private var clock: Task<Void, Never>?

        var isCallerSpeaking: Bool { !speech.isEmpty }

        func speak(_ samples: [Float]) { speech += samples }

        func requestPermission() async -> Bool { true }

        func start() {
            guard !isRunning else { return }
            isRunning = true
            clock = Task { [weak self] in
                var next = ContinuousClock.now
                while !Task.isCancelled {
                    next += .milliseconds(100)
                    try? await Task.sleep(until: next)
                    self?.tick()
                }
            }
        }

        func stop() {
            clock?.cancel()
            clock = nil
            isRunning = false
            endDelivery()
        }

        func beginDelivery() -> AsyncStream<VoicePCMChunk> {
            endDelivery()
            let (stream, continuation) = AsyncStream.makeStream(of: VoicePCMChunk.self)
            self.continuation = continuation
            return stream
        }

        func endDelivery() {
            continuation?.finish()
            continuation = nil
        }

        func play(samples: [Float], sampleRate: Int) async throws {
            playbacks.append(Playback(start: Date()))
            let index = playbacks.count - 1
            remaining = Double(samples.count) / Double(sampleRate)
            defer { remaining = 0 }
            var last = Date()
            while remaining > 0 {
                try await Task.sleep(for: .milliseconds(10))
                let now = Date()
                if !isPaused { remaining -= now.timeIntervalSince(last) }
                last = now
            }
            playbacks[index].finished = true
        }

        func pausePlayback() { isPaused = true }
        func resumePlayback() { isPaused = false }
        func stopPlayback() { isPaused = false }
        func duckPlayback(_ isDucked: Bool) { self.isDucked = isDucked }

        private func tick() {
            let spoken = speech.prefix(Self.chunk)
            var samples = (0..<Self.chunk).map { _ in
                Float.random(in: -1...1) * 1.73 * (noise + (isPlaying ? Self.echo * 0.06 : 0))
            }
            for (index, sample) in spoken.enumerated() { samples[index] += sample }
            if !speech.isEmpty {
                speech.removeFirst(spoken.count)
                if speech.isEmpty { callerStoppedAt = Date() }
            }
            let rms = (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
            continuation?.yield(VoicePCMChunk(samples: samples, rms: rms))
        }
    }
#endif
