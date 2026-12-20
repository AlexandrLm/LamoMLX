import AVFAudio
import CoreML
import FluidAudio
import Foundation

/// Where the Supertonic 3 voice model lives. Application Support rather than
/// Caches: the system may purge Caches, and the model is a ~217 MB download
/// that is kept between calls.
nonisolated enum VoiceTTSAssets {
    /// VectorEstimator build fetched from Hugging Face and run by the
    /// synthesizer. `ane-int6` runs on the Neural Engine and keeps clean
    /// output on 110-character chunks, unlike the smaller int4 build.
    static let vectorVariant = "ane-int6"

    /// Matches `vectorVariant`; the manager and the downloader must agree.
    static let vectorEstimator: Supertonic3VectorEstimator = .aneBucketed(.int6)

    static var repositoryID: String { Repo.supertonic3.rawValue }

    /// Root handed to FluidAudio. The package stores the repository under
    /// `<root>/supertonic-3`.
    static var modelsRoot: URL {
        let base =
            FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LamoMLX/Voice", isDirectory: true)
    }

    static var repoDirectory: URL {
        modelsRoot.appendingPathComponent(
            Repo.supertonic3.folderName, isDirectory: true)
    }

    /// Approximate download size of the int6 assets plus the F1 voice style.
    static let totalBytes: Int64 = 217_000_000

    static var hasAssets: Bool {
        var files = ModelNames.Supertonic3.requiredFiles(veVariant: vectorVariant)
        files.insert(Supertonic3Voice.f1.fileName)
        let root = repoDirectory
        return files.allSatisfy { file in
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(file).path)
        }
    }

    /// Creates the folder and excludes the weights from iCloud backups: the
    /// files can be downloaded again.
    static func prepareDirectory() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: modelsRoot, withIntermediateDirectories: true)
        var url = modelsRoot
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

/// Speaks a model answer aloud. The protocol keeps the call flow independent
/// of the synthesizer, so a neural TTS can replace the system voice later.
@MainActor
protocol VoiceSpeaking: AnyObject {
    /// Loads the neural voice, downloading its files on first use. `progress`
    /// receives the downloaded fraction (0...1) on the main actor.
    func prepare(
        language: String,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws
    func speak(_ text: String, language: String, completion: @escaping () -> Void)
    func stop()
    /// Releases loaded weights so their files can be removed.
    func unload()
    /// Non-nil when the call fell back to the system voice.
    var notice: String? { get }
}

/// Neural synthesis with Supertonic 3 (31 languages) running on-device
/// through CoreML and the Neural Engine via FluidAudio. Apple's system
/// synthesizer stays as a fallback for a first call without network or disk
/// space, and for a line that the neural voice fails to speak.
@MainActor
final class VoiceSpeaker: NSObject, VoiceSpeaking, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var manager: Supertonic3Manager?
    private var style: Supertonic3VoiceStyle?
    private(set) var notice: String?

    private var activeToken: UUID?
    private var completion: (() -> Void)?
    private var speechTask: Task<Void, Never>?
    private var systemUtteranceID: ObjectIdentifier?
    private var player: AVAudioPlayer?

    private let audio: VoiceAudioEngine?

    init(audio: VoiceAudioEngine? = nil) {
        self.audio = audio
        super.init()
        synthesizer.delegate = self
    }

    func prepare(
        language: String,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        if manager != nil { return }
        notice = nil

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
            let voiceStyle = try await Supertonic3ResourceDownloader.loadVoiceStyle(
                .f1, directory: root)
            try Task.checkCancellation()
            progress(0.98)

            let created = Supertonic3Manager(
                directory: root,
                computeUnits: .cpuAndNeuralEngine,
                vectorEstimator: VoiceTTSAssets.vectorEstimator)
            try await created.initialize()
            try Task.checkCancellation()
            progress(1)

            self.style = voiceStyle
            self.manager = created
        } catch {
            if Task.isCancelled || error is CancellationError {
                throw CancellationError()
            }
            fallBackToSystemVoice()
        }
    }

    private func fallBackToSystemVoice() {
        notice = String(
            localized: "Голос Supertonic 3 не загрузился — используется системный голос.")
    }

    func speak(_ text: String, language: String, completion: @escaping () -> Void) {
        stop()
        guard !text.isEmpty else {
            completion()
            return
        }
        let token = UUID()
        activeToken = token
        self.completion = completion

        if let manager, let style {
            let synthesisLanguage = Self.supertonicLanguage(for: language)
            speechTask = Task { @MainActor [weak self] in
                do {
                    let result = try await manager.synthesize(
                        text: text,
                        language: synthesisLanguage,
                        style: style,
                        totalSteps: Supertonic3Constants.defaultTotalSteps,
                        speed: Supertonic3Constants.defaultSpeed)
                    try Task.checkCancellation()
                    guard let self, self.activeToken == token else { return }
                    try await self.playSamples(samples: result.samples, sampleRate: 44_100)
                    guard self.activeToken == token, !Task.isCancelled else {
                        return
                    }
                    self.speechTask = nil
                    self.finish(token)
                } catch is CancellationError {
                    // Stopped or replaced by another utterance.
                } catch {
                    guard let self, self.activeToken == token, !Task.isCancelled else {
                        return
                    }
                    self.speechTask = nil
                    self.speakWithSystem(text: text, language: language)
                }
            }
        } else {
            speakWithSystem(text: text, language: language)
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
        let data = Self.wavData(samples: samples, sampleRate: sampleRate)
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

    /// Wraps mono Float32 samples into a 16-bit PCM WAV container, which
    /// `AVAudioPlayer` accepts on both iOS and macOS.
    nonisolated static func wavData(samples: [Float], sampleRate: Int) -> Data {
        let channelCount: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let blockAlign = channelCount * bitsPerSample / 8
        let byteRate = UInt32(sampleRate) * UInt32(blockAlign)
        let dataSize = UInt32(samples.count * MemoryLayout<Int16>.size)

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: Array("RIFF".utf8))
        appendLE(UInt32(36 + dataSize), to: &data)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendLE(UInt32(16), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(channelCount, to: &data)
        appendLE(UInt32(sampleRate), to: &data)
        appendLE(byteRate, to: &data)
        appendLE(blockAlign, to: &data)
        appendLE(bitsPerSample, to: &data)
        data.append(contentsOf: Array("data".utf8))
        appendLE(dataSize, to: &data)

        var pcm = [Int16](repeating: 0, count: samples.count)
        for (index, sample) in samples.enumerated() {
            let clamped = max(-1, min(1, sample))
            pcm[index] = Int16(clamped * Float(Int16.max))
        }
        pcm.withUnsafeBytes { bytes in
            data.append(contentsOf: bytes)
        }
        return data
    }

    nonisolated private static func appendLE<T: FixedWidthInteger>(
        _ value: T, to data: inout Data
    ) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { bytes in
            data.append(contentsOf: bytes)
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

    private func speakWithSystem(text: String, language: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(for: language)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.preUtteranceDelay = 0
        utterance.postUtteranceDelay = 0
        systemUtteranceID = ObjectIdentifier(utterance)
        synthesizer.speak(utterance)
    }

    func stop() {
        activeToken = nil
        completion = nil
        speechTask?.cancel()
        speechTask = nil
        player?.stop()
        player = nil
        audio?.stopPlayback()
        systemUtteranceID = nil
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    func unload() {
        stop()
        manager = nil
        style = nil
        notice = nil
    }

    private func finish(_ token: UUID) {
        guard activeToken == token else { return }
        activeToken = nil
        let callback = completion
        completion = nil
        callback?()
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
        guard systemUtteranceID == id else { return }
        systemUtteranceID = nil
        if let token = activeToken {
            finish(token)
        }
    }
}

private enum VoiceSpeakerError: Error {
    case playbackFailed
}
