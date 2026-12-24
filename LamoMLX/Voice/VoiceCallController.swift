import AVFAudio
import Foundation
import Observation

enum VoiceCallError: LocalizedError {
    case microphoneDenied
    case speech(String)
    case noModel
    case modelBusy
    case modelFailed(String)
    case modelMissing
    case downloadDeclined

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            String(localized: "Микрофон недоступен. Разрешите доступ в настройках устройства.")
        case .speech(let message):
            message
        case .noModel:
            String(localized: "Нужна скачанная модель LFM3-1.7B. Скачайте её в настройках.")
        case .modelBusy:
            String(localized: "Дождитесь окончания текущего ответа.")
        case .modelFailed(let message):
            String(localized: "Не удалось загрузить модель: \(message)")
        case .modelMissing:
            String(localized: "Модель не загружена. Скачайте её в настройках.")
        case .downloadDeclined:
            String(localized: "Для звонка нужны голосовые модели. Позвоните ещё раз, когда будет Wi‑Fi.")
        }
    }
}

/// Drives one voice call: listens to the user, asks the local LFM3 model for
/// a short spoken answer, reads it aloud, and listens again until the call
/// ends. Owns no MLX state: generation goes through `ChatModel.engine` in a
/// separate voice session, and the chat itself is left untouched.
@MainActor
@Observable
final class VoiceCallController {
    enum Phase: Equatable {
        case idle
        case preparing
        case listening
        case thinking
        case speaking
        case failed(String)

        var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    struct Turn: Identifiable, Equatable {
        let id: UUID
        let user: String
        var assistant: String
    }

    private(set) var phase: Phase = .idle
    private(set) var turns: [Turn] = []
    private(set) var partialUserText = ""
    /// Progress of the voice model download while the call prepares.
    private(set) var preparationDetail: String?
    /// Download fraction (0...1) while a model is being fetched for the call.
    private(set) var preparationProgress: Double?
    /// Set when the call uses the system voice instead of Supertonic 3.
    private(set) var voiceNotice: String?

    var isActive: Bool { phase != .idle }

    /// Lets go of whatever else uses the model and the speaker.
    @ObservationIgnored var onStart: () -> Void = {}

    var modelVariantTitle: String { chat.variant.title }

    var modelAuthor: String {
        ModelCatalog.family(for: chat.variant)?.author ?? ""
    }

    /// True while the caller can stop the model: during generation and speech.
    var canInterrupt: Bool { phase == .thinking || phase == .speaking }

    /// True when the user can also interrupt just by speaking. While the
    /// model speaks this needs echo-cancelled playback; during thinking the
    /// model plays no audio.
    var canInterruptByVoice: Bool {
        switch phase {
        case .thinking:
            return true
        case .speaking:
            return audio.echoCancellationEnabled && speaker.notice == nil
        default:
            return false
        }
    }

    private let chat: ChatModel
    @ObservationIgnored private let audio: VoiceAudioEngine
    @ObservationIgnored private let recognizer: VoiceRecognizer
    @ObservationIgnored private let speaker: any VoiceSpeaking
    @ObservationIgnored private var callToken = UUID()
    @ObservationIgnored private var isCallActive = false
    @ObservationIgnored private var instructions = ""
    @ObservationIgnored private var languageTag = "en-US"
    @ObservationIgnored private var selectedLanguage: VoiceLanguage?
    /// Chat model that was active before the call chose LFM3, and whether it
    /// was loaded at that moment. Both are restored when the call ends.
    @ObservationIgnored private var restoreVariant: ModelVariant?
    @ObservationIgnored private var restoreWasReady = false
    @ObservationIgnored private var lifecycleTask: Task<Void, Never>?
    @ObservationIgnored private var responseTask: Task<Void, Never>?
    @ObservationIgnored private var listenTask: Task<Void, Never>?
    @ObservationIgnored private var preparationRunning = false
    @ObservationIgnored private var toolsEnabled = false
    @ObservationIgnored private var isCaptureActive = false

    init(chat: ChatModel, speaker: (any VoiceSpeaking)? = nil) {
        let audio = VoiceAudioEngine()
        self.chat = chat
        self.audio = audio
        self.recognizer = VoiceRecognizer(audio: audio)
        self.speaker = speaker ?? VoiceSpeaker(audio: audio)
        recognizer.onPartial = { [weak self] text in self?.handlePartial(text) }
        recognizer.onFinal = { [weak self] text in self?.handleFinal(text) }
        recognizer.onError = { [weak self] message in self?.handleRecognizerError(message) }
        recognizer.onSpeechStarted = { [weak self] in self?.handleSpeechStarted() }
    }

    #if DEBUG
        /// Shows a call without a microphone or a model.
        func showPreview(phase: Phase, turns: [Turn]) {
            self.phase = phase
            self.turns = turns
            // `start()` leaves a running call alone.
            isCallActive = true
        }
    #endif

    // MARK: - Call lifecycle

    func start() {
        guard !isCallActive else { return }
        isCallActive = true
        onStart()
        turns = []
        partialUserText = ""
        preparationDetail = nil
        preparationProgress = nil
        voiceNotice = nil
        restoreVariant = nil
        restoreWasReady = false
        selectedLanguage = VoiceSettingsStore.selectedLanguage
        toolsEnabled = chat.networkToolsEnabled
        instructions = VoicePrompt.instructions(
            language: selectedLanguage, toolsEnabled: toolsEnabled,
            searchEnabled: chat.searchConfiguration.isConfigured)
        isCaptureActive = false
        beginPreparation()
    }

    /// Ends the call, releases the microphone and the voice session, and
    /// returns the chat to the model it used before the call.
    func end() {
        guard isCallActive else { return }
        isCallActive = false
        callToken = UUID()
        lifecycleTask?.cancel()
        lifecycleTask = nil
        responseTask?.cancel()
        responseTask = nil
        listenTask?.cancel()
        listenTask = nil
        recognizer.cancel()
        speaker.stop()
        audio.stop()
        isCaptureActive = false
        VoiceAudioSession.deactivate()
        partialUserText = ""
        preparationDetail = nil
        preparationProgress = nil
        voiceNotice = nil
        phase = .idle
        let engine = chat.engine
        Task { await engine.resetVoiceSession() }
        if !preparationRunning {
            restoreModelIfNeeded()
        }
    }

    /// Drops the voice weights held in memory after the call so their files
    /// can be removed from Storage. Ignored while a call is active.
    func unloadVoiceModel(_ model: VoiceModel) {
        guard !isCallActive, !preparationRunning else { return }
        switch model {
        case .speechRecognition: recognizer.unload()
        case .synthesis: speaker.unload()
        }
    }

    func retry() {
        guard isCallActive, case .failed = phase else { return }
        recognizer.cancel()
        speaker.stop()
        audio.stop()
        isCaptureActive = false
        listenTask?.cancel()
        listenTask = nil
        responseTask?.cancel()
        responseTask = nil
        VoiceAudioSession.deactivate()
        partialUserText = ""
        preparationDetail = nil
        preparationProgress = nil
        voiceNotice = nil
        beginPreparation()
    }

    private func beginPreparation() {
        let token = UUID()
        callToken = token
        phase = .preparing
        preparationDetail = nil
        preparationProgress = nil
        voiceNotice = nil
        preparationRunning = true
        lifecycleTask?.cancel()
        lifecycleTask = Task { [weak self] in
            guard let self else { return }
            await self.prepareCall(token: token)
            self.preparationRunning = false
            if self.callToken != token {
                // The call ended while the model or speech assets were loading.
                self.restoreModelIfNeeded()
            }
        }
    }

    private func prepareCall(token: UUID) async {
        do {
            let granted = await AVAudioApplication.requestRecordPermission()
            guard callToken == token, isCallActive else { return }
            guard granted else { throw VoiceCallError.microphoneDenied }

            // The voice package downloads by itself and cannot wait for Wi-Fi.
            let missing = VoiceModel.allCases.filter { !$0.isDownloaded }
            if !missing.isEmpty {
                let decision = await DownloadConsent.shared.ask(
                    title: missing.map(\.title).joined(separator: ", "),
                    bytes: missing.reduce(0) { $0 + $1.approximateBytes }, canWait: false)
                guard callToken == token, isCallActive else { return }
                guard decision == .now else { throw VoiceCallError.downloadDeclined }
            }

            try await ensureModelReady(token: token)
            guard callToken == token, isCallActive else { return }

            let recognitionTitle = String(localized: "Загрузка распознавания…")
            preparationDetail = recognitionTitle
            preparationProgress = nil
            try await recognizer.prepare(languageCode: selectedLanguage?.code) {
                [weak self] fraction in
                guard let self, self.callToken == token, self.isCallActive else { return }
                let value = min(max(fraction, 0), 1)
                self.preparationProgress = value
                let percent = Int((value * 100).rounded())
                self.preparationDetail = recognitionTitle + " \(percent)%"
            }
            guard callToken == token, isCallActive else { return }
            languageTag = recognizer.languageTag

            preparationDetail = String(localized: "Загрузка голоса…")
            preparationProgress = nil
            try await speaker.prepare(language: languageTag) { [weak self] fraction in
                guard let self, self.callToken == token, self.isCallActive else { return }
                let value = min(max(fraction, 0), 1)
                self.preparationProgress = value
                let percent = Int((value * 100).rounded())
                self.preparationDetail =
                    String(localized: "Загрузка голоса…") + " \(percent)%"
            }
            guard callToken == token, isCallActive else { return }
            preparationDetail = nil
            preparationProgress = nil
            voiceNotice = speaker.notice

            try VoiceAudioSession.activate()
            try audio.start()
            beginListening()
        } catch is CancellationError {
        } catch {
            guard callToken == token, isCallActive else { return }
            fail(error)
        }
    }

    /// Makes sure the engine holds the voice base model: the installed
    /// LFM3-1.7B checkpoint, or the already loaded model when no LFM3 is on
    /// device. Remembers the previous chat model for `end()`.
    private func ensureModelReady(token: UUID) async throws {
        if chat.isGenerating || chat.isBusy { throw VoiceCallError.modelBusy }
        let installed = ModelCatalog.variants.filter { ModelLibrary.isCached($0) }
        guard
            let target = VoiceModelSelector.select(
                current: chat.variant,
                currentIsReady: chat.isReady,
                installed: installed)
        else {
            throw VoiceCallError.noModel
        }

        if target != chat.variant {
            if restoreVariant == nil {
                restoreVariant = chat.variant
                restoreWasReady = chat.isReady
            }
            await chat.activateVariant(target)
            guard callToken == token, isCallActive else { return }
        }

        // A failed previous attempt (or restored state) starts from idle so
        // `load()` runs again instead of returning early.
        if chat.phase.isFailure {
            chat.phase = .idle
        }
        if !chat.isReady, !chat.isBusy {
            await chat.load()
            guard callToken == token, isCallActive else { return }
        }
        if case .failed(let message) = chat.phase {
            throw VoiceCallError.modelFailed(message)
        }
        guard chat.isReady else { throw VoiceCallError.modelMissing }
    }

    private func restoreModelIfNeeded() {
        guard let previous = restoreVariant else { return }
        restoreVariant = nil
        let wasReady = restoreWasReady
        restoreWasReady = false
        guard chat.variant != previous else { return }
        Task { [chat] in
            if wasReady {
                await chat.activateVariant(previous)
                if !chat.isReady, !chat.phase.isFailure {
                    await chat.load()
                }
            } else {
                await chat.releaseModel()
                if chat.phase.isFailure { chat.phase = .idle }
                chat.applyVariant(previous)
            }
        }
    }

    private func fail(_ error: Error) {
        recognizer.cancel()
        speaker.stop()
        audio.stop()
        isCaptureActive = false
        listenTask?.cancel()
        listenTask = nil
        responseTask?.cancel()
        responseTask = nil
        VoiceAudioSession.deactivate()
        partialUserText = ""
        preparationDetail = nil
        preparationProgress = nil
        voiceNotice = nil
        phase = .failed(error.localizedDescription)
    }

    // MARK: - Listening

    private func beginListening() {
        guard isCallActive else { return }
        partialUserText = ""
        phase = .listening
        startRecognition()
    }

    /// Starts microphone capture without changing the phase: used both for
    /// normal listening and to catch speech while the model is thinking or
    /// speaking.
    private func startRecognition() {
        let token = callToken
        listenTask?.cancel()
        isCaptureActive = true
        listenTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.recognizer.startListening()
            } catch is CancellationError {
            } catch {
                guard self.callToken == token, self.isCallActive else { return }
                self.fail(error)
            }
        }
    }

    /// Stops the model's answer and starts listening immediately. The
    /// recognizer's current capture session stays open if it is already
    /// running, so an utterance that triggered barge-in is not lost.
    func interrupt() {
        guard isCallActive, canInterrupt else { return }
        speaker.stop()
        responseTask?.cancel()
        responseTask = nil
        partialUserText = ""
        phase = .listening
        if !isCaptureActive {
            startRecognition()
        }
    }

    private func handleSpeechStarted() {
        guard isCallActive, phase == .thinking || phase == .speaking else { return }
        interrupt()
    }

    private func handlePartial(_ text: String) {
        guard isCallActive, phase == .listening else { return }
        partialUserText = text
    }

    private func handleFinal(_ text: String) {
        guard isCallActive, phase == .listening else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        partialUserText = ""
        isCaptureActive = false
        guard !trimmed.isEmpty else {
            beginListening()
            return
        }
        turns.append(Turn(id: UUID(), user: trimmed, assistant: ""))
        phase = .thinking
        // Keep the microphone open during generation so the user can
        // interrupt by speaking before the answer is finished.
        startRecognition()
        respond(to: trimmed, token: callToken)
    }

    private func handleRecognizerError(_ message: String) {
        guard isCallActive, phase == .listening else { return }
        fail(VoiceCallError.speech(message))
    }

    // MARK: - Answering

    private func respond(to prompt: String, token: UUID) {
        responseTask?.cancel()
        responseTask = Task { [weak self] in
            await self?.generateAnswer(for: prompt, token: token)
        }
    }

    private func generateAnswer(for prompt: String, token: UUID) async {
        guard let turn = turns.last else { return }
        let turnID = turn.id
        let previous = turns.dropLast().map {
            (user: $0.user, assistant: $0.assistant)
        }
        let request = VoiceRequest(
            instructions: instructions,
            history: VoicePrompt.history(from: previous),
            prompt: prompt,
            sampling: chat.variant.recommendedSampling,
            maxTokens: VoicePrompt.maxTokens,
            contextTokens: VoicePrompt.contextTokens,
            thinking: false,
            toolsEnabled: toolsEnabled)

        var raw = ""
        var speech = SpokenAnswer()
        do {
            for try await event in chat.engine.stream(voice: request) {
                guard isCallActive, callToken == token, !Task.isCancelled else {
                    return
                }
                if case .text(let chunk) = event {
                    raw += chunk
                    if let index = turns.firstIndex(where: { $0.id == turnID }) {
                        turns[index].assistant = AnswerCleanup.splitReasoning(raw).answer
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    if speech.add(chunk, answerSoFar: raw) { speaker.stop() }
                    say(speech.takeSentences())
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard isCallActive, callToken == token else { return }
            fail(error)
            return
        }

        guard isCallActive, callToken == token, !Task.isCancelled,
            let index = turns.firstIndex(where: { $0.id == turnID })
        else { return }

        let split = AnswerCleanup.splitReasoning(raw)
        let plain = split.answer.isEmpty ? split.reasoning : split.answer
        let text = VoiceSpeechText.clean(plain)
        guard !text.isEmpty else {
            // Nothing to say: drop the empty exchange and keep listening.
            turns.remove(at: index)
            beginListening()
            return
        }
        turns[index].assistant = text
        speech.finish()
        // The whole answer sat before a stray `</think>`.
        say(phase == .speaking ? speech.takeSentences() : speech.takeSentences(or: text))
        speaker.finish { [weak self] in
            self?.speechDidFinish(token: token)
        }
    }

    /// Speaks finished sentences while the model writes the next ones.
    private func say(_ sentences: [String]) {
        guard !sentences.isEmpty else { return }
        if phase != .speaking {
            // Without echo-cancelled playback, a hot microphone during speech
            // would hear the model itself. The interrupt button still works
            // and normal listening resumes when playback ends.
            if !audio.echoCancellationEnabled || speaker.notice != nil {
                listenTask?.cancel()
                listenTask = nil
                recognizer.cancel()
                isCaptureActive = false
            }
            phase = .speaking
        }
        for sentence in sentences { speaker.enqueue(sentence, language: languageTag) }
    }

    private func speechDidFinish(token: UUID) {
        guard isCallActive, callToken == token, phase == .speaking else { return }
        partialUserText = ""
        phase = .listening
        if !isCaptureActive {
            startRecognition()
        }
    }
}
