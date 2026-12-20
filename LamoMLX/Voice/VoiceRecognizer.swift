import FluidAudio
import Foundation

/// Errors the voice screen can show for speech capture.
enum VoiceRecognizerError: LocalizedError {
    case unavailable
    case unsupportedAudio
    case noMicrophone
    case insufficientSpace(Int)
    case incompleteDownload
    case loadFailed(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            String(localized: "Распознавание речи недоступно на этом устройстве.")
        case .unsupportedAudio:
            String(localized: "Не удалось подготовить звук с микрофона.")
        case .noMicrophone:
            String(localized: "Микрофон недоступен. Разрешите доступ в настройках устройства.")
        case .insufficientSpace(let shortfall):
            String(
                localized:
                    "Не хватает места для распознавания речи: нужно ещё ≈ \(ByteSizeFormatter.label(shortfall))."
            )
        case .incompleteDownload:
            String(
                localized:
                    "Модель распознавания загрузилась не полностью. Попробуйте ещё раз."
            )
        case .loadFailed(let message):
            String(localized: "Не удалось загрузить распознавание речи: \(message)")
        case .failed(let message):
            String(localized: "Не удалось запустить распознавание речи: \(message)")
        }
    }
}

/// Where the Nemotron 3.5 ASR model lives and which files make it complete.
nonisolated enum VoiceASRAssets {
    /// Full-vocabulary multilingual tier. 2240 ms gives the best accuracy and
    /// speed for Russian and the other non-Latin languages.
    static let languageDirectory = "multilingual"
    static let chunkMs = 2_240

    static var repositoryID: String { Repo.nemotronMultilingual.rawValue }

    static var modelsRoot: URL {
        let base =
            FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LamoMLX/Voice", isDirectory: true)
    }

    static var repoDirectory: URL {
        modelsRoot.appendingPathComponent(
            Repo.nemotronMultilingual.folderName, isDirectory: true)
    }

    static var variantDirectory: URL {
        repoDirectory
            .appendingPathComponent(languageDirectory, isDirectory: true)
            .appendingPathComponent("\(chunkMs)ms", isDirectory: true)
    }

    /// Approximate download size: the tier without its encoder plus the
    /// encoder-v2 bundle that replaces it (≈ 634 MiB).
    static let totalBytes: Int64 = 665_000_000

    static var hasAssets: Bool {
        let root = variantDirectory
        let manager = FileManager.default
        func exists(_ name: String) -> Bool {
            manager.fileExists(atPath: root.appendingPathComponent(name).path)
        }
        let hasEncoder =
            exists(ModelNames.NemotronMultilingualStreaming.encoderV2File)
            || exists(ModelNames.NemotronMultilingualStreaming.encoderFile)
        let hasDecoder =
            exists("decoder_joint.mlmodelc") || exists("decoder_joint.mlpackage")
            || (exists(ModelNames.NemotronMultilingualStreaming.decoderFile)
                && exists(ModelNames.NemotronMultilingualStreaming.jointFile))
        return exists(ModelNames.NemotronMultilingualStreaming.metadata)
            && exists(ModelNames.NemotronMultilingualStreaming.tokenizer)
            && hasEncoder && hasDecoder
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

/// Listens to the microphone with Nemotron 3.5 ASR Streaming Multilingual
/// (0.6B, CoreML/ANE via FluidAudio). Raw 16 kHz audio feeds the streaming
/// manager; a pause after speech finalizes one utterance, and the controller
/// starts a fresh listener after the reply. A fresh streaming state per turn
/// also keeps late results from an earlier utterance out of the next question.
///
/// The recognizer also runs while the model thinks and speaks: speech onset
/// fires `onSpeechStarted` before decoding starts, which lets the controller
/// stop the model for voice barge-in without losing the first words.
@MainActor
final class VoiceRecognizer {
    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onError: ((String) -> Void)?
    /// Fires once when speech is detected, before streaming decode starts.
    var onSpeechStarted: (() -> Void)?

    private(set) var languageTag = "en-US"

    private let audio: VoiceAudioEngine
    private var manager: StreamingNemotronMultilingualAsrManager?
    private var consumeTask: Task<Void, Never>?
    private var generation = 0
    private var isListening = false
    private var isFinalizing = false
    private var pendingSamples: [Float] = []
    private var preRollSamples: [Float] = []
    private var speechDetected = false
    private var speechOnsetChunks = 0
    private var silenceSamples = 0

    private static let speechRMS: Float = 0.015
    /// Three buffers (about 65 ms) above the threshold confirm speech and
    /// keep short clicks or the tail of playback from starting an utterance.
    private static let speechOnsetRequiredChunks = 3
    private static let prerollSampleCount = Int(VoiceAudioFeeder.sampleRate * 0.5)
    private static let feedBatchSize = 3_200  // 200 ms at 16 kHz
    private static let silenceSampleCount = Int(VoiceAudioFeeder.sampleRate * 0.9)

    /// BCP-47 prompt tags present in the Nemotron multilingual metadata for
    /// each language in `VoiceLanguage`.
    nonisolated static let promptTags: [String: String] = [
        "ru": "ru-RU", "en": "en-US", "ar": "ar-AR", "bg": "bg-BG",
        "hr": "hr-HR", "cs": "cs-CZ", "da": "da-DK", "nl": "nl-NL",
        "et": "et-EE", "fi": "fi-FI", "fr": "fr-FR", "de": "de-DE",
        "el": "el-GR", "hi": "hi-IN", "hu": "hu-HU", "id": "id-ID",
        "it": "it-IT", "ja": "ja-JP", "ko": "ko-KR", "lv": "lv-LV",
        "lt": "lt-LT", "pl": "pl-PL", "pt": "pt-BR", "ro": "ro-RO",
        "sk": "sk-SK", "sl": "sl-SI", "es": "es-ES", "sv": "sv-SE",
        "tr": "tr-TR", "uk": "uk-UA", "vi": "vi-VN",
    ]

    init(audio: VoiceAudioEngine) {
        self.audio = audio
    }

    nonisolated static func promptTag(for code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        return promptTags[code.lowercased()]
    }

    /// Resolves the recognition tag: an explicit language wins, otherwise the
    /// system language when the model supports it, otherwise English.
    nonisolated static func resolvedLanguageTag(
        for code: String?,
        systemLanguage: String? = nil
    ) -> String {
        if let tag = promptTag(for: code) { return tag }
        let system =
            systemLanguage ?? Locale.current.language.languageCode?.identifier ?? "en"
        if let tag = promptTag(for: system) { return tag }
        return "en-US"
    }

    /// Resolves the recognition language, downloads Nemotron on first use and
    /// loads it into memory. `progress` receives the download fraction
    /// (0...1) on the main actor.
    func prepare(
        languageCode: String?,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        let tag = Self.resolvedLanguageTag(for: languageCode)
        languageTag = tag
        if let manager {
            await manager.setLanguage(tag)
            return
        }

        do {
            try VoiceASRAssets.prepareDirectory()
        } catch {
            throw VoiceRecognizerError.loadFailed(error.localizedDescription)
        }
        if !VoiceASRAssets.hasAssets {
            // A partial earlier download may have left metadata behind; drop
            // it so downloadVariant re-checks and resumes the missing files.
            let metadata = VoiceASRAssets.variantDirectory.appendingPathComponent(
                ModelNames.NemotronMultilingualStreaming.metadata)
            try? FileManager.default.removeItem(at: metadata)
            let installed = ModelStorage.allocatedBytes(in: VoiceASRAssets.repoDirectory)
            if let shortfall = ModelStorage.shortfall(
                needed: Int(VoiceASRAssets.totalBytes),
                alreadyOnDisk: installed,
                available: ModelStorage.availableBytes(near: VoiceASRAssets.modelsRoot))
            {
                throw VoiceRecognizerError.insufficientSpace(shortfall)
            }
        }

        let report: ProgressHandler = { update in
            let fraction = update.fractionCompleted
            Task { @MainActor in
                progress(fraction)
            }
        }
        do {
            let directory = try await StreamingNemotronMultilingualAsrManager.downloadVariant(
                languageCode: "auto",
                chunkMs: VoiceASRAssets.chunkMs,
                to: VoiceASRAssets.modelsRoot,
                progressHandler: report)
            try Task.checkCancellation()
            guard VoiceASRAssets.hasAssets else {
                throw VoiceRecognizerError.incompleteDownload
            }
            progress(0.97)
            let created = StreamingNemotronMultilingualAsrManager()
            try await created.loadModels(from: directory)
            try Task.checkCancellation()
            await created.setLanguage(tag)
            manager = created
            progress(1)
        } catch {
            if Task.isCancelled || error is CancellationError {
                throw CancellationError()
            }
            if let recognizerError = error as? VoiceRecognizerError {
                throw recognizerError
            }
            throw VoiceRecognizerError.loadFailed(error.localizedDescription)
        }
    }

    /// Starts a fresh streaming session on the microphone. Finishes through
    /// `onFinal` after a pause, or through `onError` on failure.
    func startListening() async throws {
        cancel()
        guard let manager else { throw VoiceRecognizerError.unavailable }
        guard audio.isRunning else { throw VoiceRecognizerError.unavailable }

        generation &+= 1
        let token = generation
        resetUtteranceState()
        await manager.reset()
        await manager.setLanguage(languageTag)
        await manager.setPartialCallback { [weak self] text in
            Task { @MainActor [weak self] in
                self?.handleManagerPartial(text, token: token)
            }
        }
        try Task.checkCancellation()

        let stream = audio.beginDelivery()
        isListening = true
        consumeTask = Task { @MainActor [weak self] in
            await self?.consume(stream: stream, token: token)
        }
    }

    /// Stops listening and discards the open utterance.
    func cancel() {
        generation &+= 1
        stopAudio()
        consumeTask?.cancel()
        consumeTask = nil
        isFinalizing = false
        resetUtteranceState()
    }

    /// Releases the loaded recognizer so its files can be removed; the next
    /// `prepare` downloads and loads it again.
    func unload() {
        cancel()
        manager = nil
    }

    // MARK: - Streaming

    private func handleManagerPartial(_ text: String, token: Int) {
        guard isListening, generation == token, !isFinalizing else { return }
        onPartial?(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func consume(stream: AsyncStream<VoicePCMChunk>, token: Int) async {
        guard let manager = self.manager else { return }
        for await chunk in stream {
            guard isListening, generation == token, !isFinalizing else { return }
            if !speechDetected {
                guard chunk.rms >= Self.speechRMS else {
                    speechOnsetChunks = 0
                    appendPreRoll(chunk.samples)
                    continue
                }
                speechOnsetChunks += 1
                appendPreRoll(chunk.samples)
                guard speechOnsetChunks >= Self.speechOnsetRequiredChunks else {
                    continue
                }
                speechDetected = true
                speechOnsetChunks = 0
                silenceSamples = 0
                pendingSamples = preRollSamples
                preRollSamples.removeAll(keepingCapacity: true)
                onSpeechStarted?()
            } else {
                if chunk.rms >= Self.speechRMS {
                    silenceSamples = 0
                } else {
                    silenceSamples += chunk.samples.count
                }
                pendingSamples.append(contentsOf: chunk.samples)
            }

            if silenceSamples >= Self.silenceSampleCount {
                await finalizeUtterance(token: token, manager: manager)
                return
            }

            if pendingSamples.count >= Self.feedBatchSize {
                let batch = pendingSamples
                pendingSamples.removeAll(keepingCapacity: true)
                do {
                    try Task.checkCancellation()
                    _ = try await manager.process(samples: batch)
                } catch is CancellationError {
                    return
                } catch {
                    guard isListening, generation == token else { return }
                    stopAudio()
                    onError?(Self.message(for: error))
                    return
                }
            }
        }
    }

    private func finalizeUtterance(
        token: Int,
        manager: StreamingNemotronMultilingualAsrManager
    ) async {
        guard isListening, generation == token else { return }
        isFinalizing = true
        stopAudio()
        let remaining = pendingSamples
        pendingSamples.removeAll(keepingCapacity: true)
        preRollSamples.removeAll(keepingCapacity: true)
        do {
            if !remaining.isEmpty {
                _ = try await manager.process(samples: remaining)
            }
            let text = try await manager.finish()
            await manager.reset()
            guard generation == token else { return }
            onFinal?(text.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch is CancellationError {
        } catch {
            guard generation == token, !Task.isCancelled else { return }
            onError?(Self.message(for: error))
        }
    }

    private func appendPreRoll(_ samples: [Float]) {
        preRollSamples.append(contentsOf: samples)
        let overflow = preRollSamples.count - Self.prerollSampleCount
        if overflow > 0 {
            preRollSamples.removeFirst(overflow)
        }
    }

    private func resetUtteranceState() {
        pendingSamples.removeAll(keepingCapacity: true)
        preRollSamples.removeAll(keepingCapacity: true)
        speechDetected = false
        speechOnsetChunks = 0
        silenceSamples = 0
    }

    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: - Teardown

    private func stopAudio() {
        isListening = false
        audio.endDelivery()
    }
}
