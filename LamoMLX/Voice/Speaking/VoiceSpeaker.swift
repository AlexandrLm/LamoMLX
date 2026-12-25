import AVFAudio
import CoreML
import FluidAudio
import Foundation
import os

/// Speaks a model answer aloud. The protocol keeps the call flow independent
/// of the synthesizer, so a neural TTS can replace the system voice later.
@MainActor
protocol VoiceSpeaking: AnyObject, Sendable {
    /// Non-nil when the call fell back to the system voice.
    var notice: String? { get }
    /// The sentence with this number, counted from the start of the answer,
    /// is being heard.
    var onLineStarted: (Int) -> Void { get set }
    var persona: VoicePersona { get set }
    /// 1 is the natural speed.
    var speed: Double { get set }

    /// Loads the neural voice, downloading its files on first use. `progress`
    /// receives the downloaded fraction (0...1) on the main actor.
    func prepare(
        language: String,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws
    /// Starts a new answer. A held one is synthesized but not heard yet.
    func begin(isHeld: Bool)
    func releaseAnswer()
    /// Adds a sentence to what is being spoken; the first one starts at once.
    func enqueue(_ text: String, language: String)
    /// Runs `completion` when everything added so far has been spoken. It is
    /// not called after `stop()`.
    func finish(completion: @escaping () -> Void)
    func pause()
    func resume()
    func stop()
    /// Releases loaded weights so their files can be removed.
    func unload()
}

/// Neural synthesis with Supertonic 3 (31 languages) running on-device
/// through CoreML and the Neural Engine via FluidAudio. Apple's system
/// synthesizer stays as a fallback for a first call without network or disk
/// space, and for a line that the neural voice fails to speak.
@MainActor
final class VoiceSpeaker: NSObject, VoiceSpeaking, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var manager: Supertonic3Manager?
    private var styles: [VoicePersona: Supertonic3VoiceStyle] = [:]
    private(set) var notice: String?
    var onLineStarted: (Int) -> Void = { _ in }
    var persona = VoicePersona.standard
    var speed = 1.0

    private var queue: VoiceSpeechQueue<Line>?
    private var lineLanguage = "en-US"
    private var systemUtterance: (id: ObjectIdentifier, done: CheckedContinuation<Void, Never>)?
    private var player: AVAudioPlayer?

    private let audio: (any VoiceAudioIO)?

    /// A sentence ready to be played.
    private enum Line: Sendable {
        case samples([Float])
        /// The neural voice is missing or failed on this sentence.
        case system(String, language: String)
    }

    init(audio: (any VoiceAudioIO)? = nil) {
        self.audio = audio
        super.init()
        synthesizer.delegate = self
    }

    func prepare(
        language: String,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        notice = nil
        if manager != nil {
            await loadStyle()
            return
        }

        let root = VoiceTTSAssets.modelsRoot
        do {
            try VoiceTTSAssets.prepareDirectory()
        } catch {
            fallBackToSystemVoice()
            return
        }
        if !VoiceTTSAssets.hasAssets {
            let installed = ModelStorage.allocatedBytes(in: VoiceTTSAssets.repoDirectory)
            if ModelStorage.shortfall(
                needed: Int(VoiceTTSAssets.totalBytes),
                alreadyOnDisk: installed,
                available: ModelStorage.availableBytes(near: root)) != nil
            {
                fallBackToSystemVoice()
                return
            }
        }

        let report: ProgressHandler = { update in
            let fraction = update.fractionCompleted
            Task { @MainActor in
                progress(fraction)
            }
        }
        do {
            _ = try await Supertonic3ResourceDownloader.ensureModels(
                directory: root,
                veVariant: VoiceTTSAssets.vectorVariant,
                progressHandler: report)
            try Task.checkCancellation()

            // The voice style is small; keep progress near the end while it
            // and the CoreML models load.
            progress(0.97)
            styles[.standard] = try await Supertonic3ResourceDownloader.loadVoiceStyle(
                VoicePersona.standard.style, directory: root)
            await loadStyle()
            try Task.checkCancellation()
            progress(0.98)

            let created = Supertonic3Manager(
                directory: root,
                computeUnits: .cpuAndNeuralEngine,
                vectorEstimator: VoiceTTSAssets.vectorEstimator)
            try await created.initialize()
            try Task.checkCancellation()
            manager = created
            // The parts for short and for long sentences load with the first
            // of each: not in the caller's time.
            _ = try await synthesize("Hello.", language: "en")
            progress(1)
        } catch {
            if Task.isCancelled || error is CancellationError {
                throw CancellationError()
            }
            AppLog.voice.error("Voice did not load: \(error, privacy: .public)")
            manager = nil
            fallBackToSystemVoice()
        }
    }

    /// The chosen voice is a 300 KB file; without a network the standard one speaks.
    private func loadStyle() async {
        guard styles[persona] == nil else { return }
        do {
            styles[persona] = try await Supertonic3ResourceDownloader.loadVoiceStyle(
                persona.style, directory: VoiceTTSAssets.modelsRoot)
        } catch {
            AppLog.voice.error("Voice style did not load: \(error, privacy: .public)")
        }
    }

    private func fallBackToSystemVoice() {
        notice = String(
            localized: "Голос Supertonic 3 не загрузился — используется системный голос.")
    }

    func begin(isHeld: Bool) {
        stop()
        queue = makeQueue(isHeld: isHeld)
    }

    func releaseAnswer() { queue?.release() }

    func enqueue(_ text: String, language: String) {
        guard !text.isEmpty else { return }
        lineLanguage = language
        if queue == nil { queue = makeQueue(isHeld: false) }
        queue?.add(text)
    }

    func finish(completion: @escaping () -> Void) {
        guard let queue else {
            completion()
            return
        }
        queue.finish { [weak self] in
            self?.queue = nil
            completion()
        }
    }

    func pause() {
        audio?.pausePlayback()
        if synthesizer.isSpeaking { synthesizer.pauseSpeaking(at: .immediate) }
    }

    func resume() {
        audio?.resumePlayback()
        if synthesizer.isPaused { synthesizer.continueSpeaking() }
    }

    private func makeQueue(isHeld: Bool) -> VoiceSpeechQueue<Line> {
        let queue = VoiceSpeechQueue<Line>(
            isHeld: isHeld,
            render: { [weak self] text in
                guard let self else { throw CancellationError() }
                return try await self.render(text, language: self.lineLanguage)
            },
            play: { [weak self] line in try await self?.play(line) })
        queue.onLineStarted = { [weak self] in self?.onLineStarted($0) }
        return queue
    }

    private func render(_ text: String, language: String) async throws -> Line {
        do {
            let spoken = VoiceSpeechText.spoken(text, language: language)
            guard let samples = try await synthesize(spoken, language: language) else {
                return .system(text, language: language)
            }
            return .samples(samples)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            AppLog.voice.error("Synthesis failed: \(error, privacy: .public)")
            return .system(text, language: language)
        }
    }

    /// Nil when the neural voice is not loaded.
    func synthesize(_ text: String, language: String) async throws -> [Float]? {
        guard let manager, let style = styles[persona] ?? styles[.standard] else { return nil }
        let result = try await manager.synthesize(
            text: text,
            language: Self.supertonicLanguage(for: language),
            style: style,
            totalSteps: Supertonic3Constants.defaultTotalSteps,
            speed: Supertonic3Constants.defaultSpeed * Float(speed))
        return Self.trimmed(result.samples)
    }

    /// Sentences follow each other with a breath between them, not with the
    /// silence the synthesizer adds around every one.
    nonisolated static func trimmed(_ samples: [Float], sampleRate: Int = 44_100) -> [Float] {
        let audible: Float = 0.004
        guard let first = samples.firstIndex(where: { abs($0) > audible }),
            let last = samples.lastIndex(where: { abs($0) > audible })
        else { return samples }
        let start = max(0, first - sampleRate * 3 / 100)
        let end = min(samples.count, last + sampleRate * 22 / 100)
        return Array(samples[start..<end])
    }

    private func play(_ line: Line) async throws {
        switch line {
        case .samples(let samples): try await playSamples(samples: samples, sampleRate: 44_100)
        case .system(let text, let language): await speakWithSystem(text: text, language: language)
        }
    }

    // MARK: - Neural playback

    /// Routes PCM through the call's shared audio engine so voice processing
    /// can cancel the playback echo from the microphone. Falls back to
    /// `AVAudioPlayer` when no shared engine is attached.
    private func playSamples(samples: [Float], sampleRate: Int) async throws {
        if let audio {
            try await audio.play(samples: samples, sampleRate: sampleRate)
        } else {
            try await play(samples: samples, sampleRate: sampleRate)
        }
    }

    /// Plays the 44.1 kHz mono PCM returned by Supertonic through
    /// `AVAudioPlayer`, staying cancellable for the whole utterance.
    private func play(samples: [Float], sampleRate: Int) async throws {
        player?.stop()
        player = nil
        guard !samples.isEmpty else { return }
        let data = try AudioWAV.data(
            from: samples, sampleRate: Double(sampleRate), normalize: false)
        let player = try AVAudioPlayer(data: data)
        player.prepareToPlay()
        self.player = player
        defer {
            player.stop()
            if self.player === player {
                self.player = nil
            }
        }
        guard player.play() else {
            throw VoiceSpeakerError.playbackFailed
        }
        while player.isPlaying {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Maps a BCP-47 tag such as `ru-RU` to one of the 31 Supertonic codes;
    /// numeric or unknown tags use the language-agnostic "na".
    nonisolated static func supertonicLanguage(for tag: String) -> String {
        let code =
            tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
            .map(String.init) ?? tag.lowercased()
        return Supertonic3Constants.availableLanguages.contains(code) ? code : "na"
    }

    // MARK: - System fallback

    private func speakWithSystem(text: String, language: String) async {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(for: language)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.preUtteranceDelay = 0
        utterance.postUtteranceDelay = 0
        await withCheckedContinuation { continuation in
            systemUtterance?.done.resume()
            systemUtterance = (ObjectIdentifier(utterance), continuation)
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        queue?.stop()
        queue = nil
        player?.stop()
        player = nil
        audio?.stopPlayback()
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        systemUtterance?.done.resume()
        systemUtterance = nil
    }

    func unload() {
        stop()
        manager = nil
        styles = [:]
        notice = nil
    }

    /// Highest-quality installed system voice for the call language. Used
    /// when the neural voice is not available.
    static func voice(for language: String) -> AVSpeechSynthesisVoice? {
        let target = language.lowercased()
        let prefix = target.split(separator: "-").first.map(String.init) ?? target
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter { voice in
            let id = voice.language.lowercased()
            return id == target || id.hasPrefix(prefix + "-") || id == prefix
        }
        if let best = candidates.max(by: { $0.quality.rawValue < $1.quality.rawValue }) {
            return best
        }
        return AVSpeechSynthesisVoice(language: language)
            ?? AVSpeechSynthesisVoice(language: Locale.current.identifier)
    }

    // Delegate callbacks can arrive off the main actor; hop before touching
    // the stored utterance and completion.
    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.systemSpeechEnded(id) }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.systemSpeechEnded(id) }
    }

    private func systemSpeechEnded(_ id: ObjectIdentifier) {
        guard systemUtterance?.id == id else { return }
        systemUtterance?.done.resume()
        systemUtterance = nil
    }
}

private enum VoiceSpeakerError: Error {
    case playbackFailed
}
