import AVFAudio
import Accelerate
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

/// One 16 kHz mono Float32 microphone buffer and its RMS level.
nonisolated struct VoicePCMChunk: Sendable {
    let samples: [Float]
    let rms: Float
}

/// Resamples microphone buffers to 16 kHz mono Float32 on the audio thread
/// and measures their RMS level for endpointing.
nonisolated final class VoiceAudioFeeder: @unchecked Sendable {
    static let sampleRate: Double = 16_000
    private let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private let converter: AVAudioConverter?
    private var isActive = true

    init?(inputFormat: AVAudioFormat) {
        guard
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: Self.sampleRate,
                channels: 1,
                interleaved: false)
        else { return nil }
        let converter: AVAudioConverter?
        if inputFormat == outputFormat {
            converter = nil
        } else if let created = AVAudioConverter(from: inputFormat, to: outputFormat) {
            converter = created
        } else {
            return nil
        }
        self.inputFormat = inputFormat
        self.outputFormat = outputFormat
        self.converter = converter
    }

    func stop() {
        isActive = false
    }

    func chunk(from buffer: AVAudioPCMBuffer) -> VoicePCMChunk? {
        guard isActive, let converted = convert(buffer) else { return nil }
        let count = Int(converted.frameLength)
        guard count > 0, let channel = converted.floatChannelData?[0] else { return nil }
        var rms: Float = 0
        vDSP_rmsqv(channel, 1, &rms, vDSP_Length(count))
        let samples = Array(UnsafeBufferPointer(start: channel, count: count))
        return VoicePCMChunk(samples: samples, rms: rms)
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
        let ratio = outputFormat.sampleRate / max(inputFormat.sampleRate, 1)
        let capacity =
            AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard
            let output = AVAudioPCMBuffer(
                pcmFormat: outputFormat, frameCapacity: capacity)
        else { return nil }
        var error: NSError?
        var supplied = false
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard error == nil, status == .haveData || status == .inputRanDry else {
            return nil
        }
        return output
    }
}

/// Listens to the microphone with Nemotron 3.5 ASR Streaming Multilingual
/// (0.6B, CoreML/ANE via FluidAudio). Raw 16 kHz audio feeds the streaming
/// manager; a pause after speech finalizes one utterance, and the controller
/// starts a fresh listener after the reply. A fresh streaming state per turn
/// also keeps late results from an earlier utterance out of the next question.
@MainActor
final class VoiceRecognizer {
    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private(set) var languageTag = "en-US"

    private var manager: StreamingNemotronMultilingualAsrManager?
    private var audioEngine: AVAudioEngine?
    private var feeder: VoiceAudioFeeder?
    private var inputContinuation: AsyncStream<VoicePCMChunk>.Continuation?
    private var consumeTask: Task<Void, Never>?
    private var generation = 0
    private var isListening = false
    private var hasTap = false
    private var isFinalizing = false
    private var pendingSamples: [Float] = []
    private var preRollSamples: [Float] = []
    private var speechDetected = false
    private var silenceSamples = 0

    private static let speechRMS: Float = 0.015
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

        let (stream, continuation) = AsyncStream.makeStream(of: VoicePCMChunk.self)
        inputContinuation = continuation

        // A fresh engine per turn: a stopped engine keeps reporting a stale
        // hardware format after a route change.
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let hardwareFormat = input.outputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            cancel()
            throw VoiceRecognizerError.noMicrophone
        }
        guard let feeder = VoiceAudioFeeder(inputFormat: hardwareFormat) else {
            cancel()
            throw VoiceRecognizerError.unsupportedAudio
        }
        self.feeder = feeder
        audioEngine = engine

        input.installTap(
            onBus: 0, bufferSize: 1_024, format: hardwareFormat,
            block: Self.makeTapBlock(feeder: feeder, continuation: continuation))
        hasTap = true

        engine.prepare()
        do {
            try engine.start()
        } catch {
            cancel()
            throw VoiceRecognizerError.failed(error.localizedDescription)
        }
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
                    appendPreRoll(chunk.samples)
                    continue
                }
                speechDetected = true
                silenceSamples = 0
                pendingSamples = preRollSamples
                preRollSamples.removeAll(keepingCapacity: true)
                pendingSamples.append(contentsOf: chunk.samples)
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
        silenceSamples = 0
    }

    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    /// Builds the tap callback outside the main actor. The audio thread calls
    /// this block directly; under the project's default main-actor isolation
    /// a closure formed in a main-actor method would trap there.
    nonisolated private static func makeTapBlock(
        feeder: VoiceAudioFeeder,
        continuation: AsyncStream<VoicePCMChunk>.Continuation
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            if let chunk = feeder.chunk(from: buffer) {
                continuation.yield(chunk)
            }
        }
    }

    // MARK: - Teardown

    private func stopAudio() {
        isListening = false
        feeder?.stop()
        feeder = nil
        if let engine = audioEngine {
            if hasTap {
                engine.inputNode.removeTap(onBus: 0)
                hasTap = false
            }
            engine.stop()
        }
        audioEngine = nil
        inputContinuation?.finish()
        inputContinuation = nil
    }
}
