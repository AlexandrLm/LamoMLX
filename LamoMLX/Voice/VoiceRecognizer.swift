import AVFAudio
import CoreMedia
import Foundation
import Speech

/// Errors the voice screen can show for speech capture.
enum VoiceRecognizerError: LocalizedError {
    case unavailable
    case unsupportedLanguage
    case unsupportedAudio
    case noMicrophone
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            String(localized: "Распознавание речи недоступно на этом устройстве.")
        case .unsupportedLanguage:
            String(localized: "Распознавание речи не поддерживает ваш язык.")
        case .unsupportedAudio:
            String(localized: "Не удалось подготовить звук с микрофона.")
        case .noMicrophone:
            String(localized: "Микрофон недоступен. Разрешите доступ в настройках устройства.")
        case .failed(let message):
            String(localized: "Не удалось запустить распознавание речи: \(message)")
        }
    }
}

/// Converts microphone buffers to the analyzer's format on the audio thread
/// and stamps each buffer on one continuous timeline.
nonisolated final class VoiceAudioFeeder: @unchecked Sendable {
    private let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private let converter: AVAudioConverter?
    private var framePosition: AVAudioFramePosition = 0
    private var isActive = true

    init?(inputFormat: AVAudioFormat, outputFormat: AVAudioFormat) {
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

    func input(from buffer: AVAudioPCMBuffer) -> AnalyzerInput? {
        guard isActive, let converted = convert(buffer), converted.frameLength > 0 else {
            return nil
        }
        let start = CMTime(
            value: CMTimeValue(framePosition),
            timescale: CMTimeScale(outputFormat.sampleRate.rounded()))
        framePosition += AVAudioFramePosition(converted.frameLength)
        return AnalyzerInput(buffer: converted, bufferStartTime: start)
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

/// Listens to the microphone with Apple's on-device `SpeechAnalyzer` and
/// `SpeechTranscriber`. One analyzer runs per utterance: a real pause
/// finalizes the text, and the controller starts a fresh listener after the
/// reply. A fresh analyzer per turn also keeps late results from an earlier
/// utterance out of the next question.
@MainActor
final class VoiceRecognizer {
    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private(set) var languageTag = "en-US"

    private var locale: Locale?
    private var analyzer: SpeechAnalyzer?
    private var audioEngine: AVAudioEngine?
    private var feeder: VoiceAudioFeeder?
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analysisTask: Task<Void, Never>?
    private var resultsTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var generation = 0
    private var isListening = false
    private var hasTap = false
    private var finalizedText = ""
    private var volatileText = ""

    /// Resolves the recognition language and installs its on-device model
    /// when needed. The first install can take a while on a slow network.
    /// A nil `languageCode` follows the system language; an explicit code
    /// must be supported by `SpeechTranscriber` on this device.
    func prepare(languageCode: String?) async throws {
        guard SpeechTranscriber.isAvailable else {
            throw VoiceRecognizerError.unavailable
        }
        guard let resolved = await Self.resolveLocale(languageCode: languageCode) else {
            throw VoiceRecognizerError.unsupportedLanguage
        }
        let transcriber = SpeechTranscriber(
            locale: resolved, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(
            supporting: [transcriber])
        {
            try await request.downloadAndInstall()
        }
        locale = resolved
        languageTag = resolved.identifier(.bcp47)
    }

    private static func resolveLocale(languageCode: String?) async -> Locale? {
        if let languageCode, !languageCode.isEmpty {
            return await SpeechTranscriber.supportedLocale(
                equivalentTo: Locale(identifier: languageCode))
        }
        let candidates = [
            Locale.current,
            Locale(identifier: "ru_RU"),
            Locale(identifier: "en_US"),
        ]
        for candidate in candidates {
            if let supported = await SpeechTranscriber.supportedLocale(
                equivalentTo: candidate)
            {
                return supported
            }
        }
        return nil
    }

    /// Starts a fresh analyzer session on the microphone. Finishes through
    /// `onFinal` once the speaker pauses, or through `onError` on failure.
    func startListening() async throws {
        cancel()
        guard let locale else { throw VoiceRecognizerError.unavailable }

        generation &+= 1
        let token = generation
        finalizedText = ""
        volatileText = ""

        let transcriber = SpeechTranscriber(
            locale: locale, preset: .progressiveTranscription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer

        let fallbackFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1,
            interleaved: true)!
        let format =
            await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
            ?? fallbackFormat
        try Task.checkCancellation()
        try await analyzer.prepareToAnalyze(in: format)
        try Task.checkCancellation()

        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        inputContinuation = continuation

        resultsTask = Task { @MainActor [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { return }
                    self.handle(result, token: token)
                }
            } catch is CancellationError {
            } catch {
                guard let self else { return }
                self.handleFailure(error, token: token)
            }
        }

        analysisTask = Task { @MainActor [weak self] in
            do {
                _ = try await analyzer.analyzeSequence(stream)
            } catch is CancellationError {
            } catch {
                guard let self else { return }
                self.handleFailure(error, token: token)
            }
        }

        // A fresh engine per turn: a stopped engine keeps reporting a stale
        // hardware format after a route change.
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let hardwareFormat = input.outputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            cancel()
            throw VoiceRecognizerError.noMicrophone
        }
        guard
            let feeder = VoiceAudioFeeder(
                inputFormat: hardwareFormat, outputFormat: format)
        else {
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
    }

    /// Stops listening and discards the open utterance.
    func cancel() {
        generation &+= 1
        stopAudio()
    }

    // MARK: - Results

    private func handle(_ result: SpeechTranscriber.Result, token: Int) {
        guard isListening, generation == token else { return }
        let text = String(result.text.characters)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if result.isFinal {
            if !text.isEmpty {
                finalizedText = Self.join(finalizedText, text)
            }
            volatileText = ""
            onPartial?(finalizedText)
            scheduleCommit(after: .milliseconds(350), token: token)
        } else if !text.isEmpty {
            volatileText = text
            onPartial?(Self.join(finalizedText, volatileText))
            // A safety valve: the engine does not promise a final result for
            // every utterance. After a long silence, commit the partial text.
            scheduleCommit(after: .milliseconds(2_000), token: token)
        }
    }

    private func scheduleCommit(after delay: Duration, token: Int) {
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.commitUtterance(token: token)
        }
    }

    private func commitUtterance(token: Int) {
        guard isListening, generation == token else { return }
        let text = Self.join(finalizedText, volatileText)
        guard !text.isEmpty else { return }
        stopAudio()
        onFinal?(text)
    }

    private func handleFailure(_ error: Error, token: Int) {
        guard isListening, generation == token else { return }
        let message =
            (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        stopAudio()
        onError?(message)
    }

    private static func join(_ first: String, _ second: String) -> String {
        let a = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = second.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }

    /// Builds the tap callback outside the main actor. The audio thread calls
    /// this block directly; under the project's default main-actor isolation
    /// a closure formed in a main-actor method would trap there.
    nonisolated private static func makeTapBlock(
        feeder: VoiceAudioFeeder,
        continuation: AsyncStream<AnalyzerInput>.Continuation
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            if let input = feeder.input(from: buffer) {
                continuation.yield(input)
            }
        }
    }

    // MARK: - Teardown

    private func stopAudio() {
        isListening = false
        settleTask?.cancel()
        settleTask = nil
        resultsTask?.cancel()
        resultsTask = nil
        analysisTask?.cancel()
        analysisTask = nil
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
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
    }
}
