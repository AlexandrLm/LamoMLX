import FluidAudio
import Foundation
import os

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
                    "Не хватает места для распознавания речи: нужно ещё ≈ \(ByteSizeFormatter.file(shortfall))."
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

/// Turns speech into text, phrase by phrase.
nonisolated protocol VoiceTranscribing: Sendable {
    /// Forgets what was said before.
    func begin() async
    func add(_ samples: [Float]) async throws
    /// The phrase so far. Falls behind the speech by up to one model chunk.
    func partial() async -> String
    /// Text since the previous call. More speech may follow.
    func finishPhrase() async throws -> String
    /// A quick look at an unfinished phrase, from its beginning.
    func preview(_ samples: [Float]) async throws -> String
}

/// Nemotron 3.5 ASR Streaming Multilingual (0.6B, CoreML on the Neural Engine
/// via FluidAudio).
///
/// The model reads 2.24 s at a time, so words of a short question would
/// appear only after it has ended. A second stream on the same weights reads
/// the open phrase again and again and gives the live text.
actor NemotronTranscriber: VoiceTranscribing {
    private let stream = StreamingNemotronMultilingualAsrManager()
    private let sketch = StreamingNemotronMultilingualAsrManager()

    init(directory: URL) async throws {
        let models = try await StreamingNemotronMultilingualAsrManager.preloadShared(from: directory)
        try await stream.loadFromShared(models)
        try await sketch.loadFromShared(models)
        // The first pass prepares the Neural Engine: not in the caller's time.
        _ = try await preview([Float](repeating: 0, count: Int(VoiceAudioFeeder.sampleRate)))
    }

    func setLanguage(_ tag: String) async {
        await stream.setLanguage(tag)
        await sketch.setLanguage(tag)
    }

    func begin() async { await stream.reset() }

    func add(_ samples: [Float]) async throws { _ = try await stream.process(samples: samples) }

    func partial() async -> String { await stream.getPartialTranscript() }

    func finishPhrase() async throws -> String { try await stream.finish() }

    func preview(_ samples: [Float]) async throws -> String {
        await sketch.reset()
        _ = try await sketch.process(samples: samples)
        return try await sketch.finish()
    }
}

/// Downloads the models that hear the caller and keeps them loaded.
@MainActor
final class VoiceRecognizer {
    private(set) var languageTag = "en-US"
    private(set) var transcriber: (any VoiceTranscribing)?
    /// Nil when it could not be loaded: loudness then decides what is speech.
    private(set) var activity: (any VoiceActivityDetecting)?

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

    init(
        transcriber: (any VoiceTranscribing)? = nil, activity: (any VoiceActivityDetecting)? = nil
    ) {
        self.transcriber = transcriber
        self.activity = activity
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

    /// Resolves the recognition language, downloads the models on first use and
    /// loads them. `progress` receives the download fraction (0...1).
    func prepare(
        languageCode: String?,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        languageTag = Self.resolvedLanguageTag(for: languageCode)
        if transcriber == nil { transcriber = try await loadTranscriber(progress: progress) }
        if let nemotron = transcriber as? NemotronTranscriber {
            await nemotron.setLanguage(languageTag)
            if activity == nil { activity = await Self.loadActivityDetector() }
        }
    }

    /// Releases the loaded models so their files can be removed; the next
    /// `prepare` loads them again.
    func unload() {
        transcriber = nil
        activity = nil
    }

    private func loadTranscriber(
        progress: @escaping @MainActor (Double) -> Void
    ) async throws -> NemotronTranscriber {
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
            Task { @MainActor in progress(fraction) }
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
            let created = try await NemotronTranscriber(directory: directory)
            try Task.checkCancellation()
            return created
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

    /// The detector is 1 MB and comes with the first call that has a network.
    private static func loadActivityDetector() async -> SileroActivityDetector? {
        do {
            return try await SileroActivityDetector(directory: VoiceASRAssets.activityDirectory)
        } catch {
            AppLog.voice.error("Speech detector is unavailable: \(error, privacy: .public)")
            return nil
        }
    }
}
