import Foundation
import Observation
import os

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
/// separate voice session, and the open chat is left untouched.
///
/// Listening never stops: `+Listening` turns what is heard into questions,
/// `+Answering` writes and speaks the answers, `+Preparation` loads models.
@MainActor
@Observable
final class VoiceCallController {
    enum Phase: Equatable {
        case idle
        case preparing
        case listening
        case thinking
        case speaking
        /// A phone call or another app took the sound.
        case onHold
        case failed(String)

        var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    // MARK: - What the screen shows

    var phase: Phase = .idle
    var turns: [VoiceTurn] = []
    /// What the caller is saying right now.
    var partialUserText = ""
    /// Progress of the voice model download while the call prepares.
    var preparationDetail: String?
    /// Download fraction (0...1) while a model is being fetched for the call.
    var preparationProgress: Double?
    /// Set when the call uses the system voice instead of Supertonic 3, or an
    /// answer failed.
    var voiceNotice: String?
    private(set) var isMuted = false
    /// When the call could first hear the caller.
    var connectedAt: Date?

    var isActive: Bool { phase != .idle }
    var modelVariantTitle: String { chat.variant.title }

    /// True while the caller can stop the model: during generation and speech.
    var canInterrupt: Bool { phase == .thinking || phase == .speaking }

    /// True when the user can also interrupt just by speaking. While the
    /// model speaks this needs echo-cancelled playback; during thinking the
    /// model plays no audio.
    var canInterruptByVoice: Bool {
        switch phase {
        case .thinking: !isMuted
        case .speaking: !isMuted && hearsOverPlayback
        default: false
        }
    }

    /// Loudness of whoever is speaking, for the picture.
    var level: VoiceLevelMeter { phase == .speaking ? audio.outputLevel : audio.inputLevel }

    // MARK: - Parts

    /// Lets go of whatever else uses the model and the speaker.
    @ObservationIgnored var onStart: () -> Void = {}

    @ObservationIgnored let chat: ChatModel
    @ObservationIgnored let audio: any VoiceAudioIO
    @ObservationIgnored let recognizer: VoiceRecognizer
    @ObservationIgnored let listener: VoiceListener
    @ObservationIgnored let speaker: any VoiceSpeaking
    @ObservationIgnored private let loadPreferences: () -> VoicePreferences

    // MARK: - State of the call

    @ObservationIgnored var callToken = UUID()
    /// Also the chat the call becomes.
    @ObservationIgnored private var callID = UUID()
    @ObservationIgnored var isCallActive = false
    @ObservationIgnored var preferences = VoicePreferences()
    @ObservationIgnored var instructions = ""
    @ObservationIgnored var toolsEnabled = false
    /// Chat model that was active before the call chose LFM3, and whether it
    /// was loaded at that moment. Both are restored when the call ends.
    @ObservationIgnored var restoreVariant: ModelVariant?
    @ObservationIgnored var restoreWasReady = false
    @ObservationIgnored var preparationRunning = false
    /// Downloaded fractions of the voice models that were missing.
    @ObservationIgnored var downloads: [VoiceModel: Double] = [:]
    @ObservationIgnored private var lifecycleTask: Task<Void, Never>?
    @ObservationIgnored private var unloadTask: Task<Void, Never>?

    /// The answer to a phrase that may still go on. Not shown and not heard.
    @ObservationIgnored var draft: VoiceTurn?
    @ObservationIgnored var answerTask: Task<Void, Never>?
    /// The caller spoke over the answer; it waits to learn whether it was a
    /// question or a nod.
    @ObservationIgnored var isAnswerSuspended = false
    @ObservationIgnored var phaseBeforeSuspension = Phase.speaking
    /// The sentence whose turn came while the answer was paused.
    @ObservationIgnored var lineOnHold: Int?
    /// The beginning of a phrase whose answer nobody has heard yet.
    @ObservationIgnored var phrasePrefix = ""
    /// Lines like "Сейчас посмотрю" that are not a part of the answer.
    @ObservationIgnored var fillerCount = 0
    /// Exchanges older than this are not sent to the model.
    @ObservationIgnored var historyStart = 0
    @ObservationIgnored var failuresInRow = 0
    /// A question the call was put on hold with; answered when it goes on.
    @ObservationIgnored private var unanswered: String?

    /// An answer to the last turn is being written or spoken.
    private var isAnswering: Bool { answerTask != nil && draft == nil && !turns.isEmpty }
    @ObservationIgnored private var isAway = false

    init(
        chat: ChatModel, audio: any VoiceAudioIO = VoiceAudioEngine(),
        recognizer: VoiceRecognizer? = nil, speaker: (any VoiceSpeaking)? = nil,
        preferences: @escaping () -> VoicePreferences = { VoiceSettingsStore.load() }
    ) {
        self.chat = chat
        self.audio = audio
        self.recognizer = recognizer ?? VoiceRecognizer()
        self.listener = VoiceListener(audio: audio)
        self.speaker = speaker ?? VoiceSpeaker(audio: audio)
        self.loadPreferences = preferences
        listener.onEvent = { [weak self] in self?.handle($0) }
        self.speaker.onLineStarted = { [weak self] in self?.lineStarted($0) }
        audio.onInterruption = { [weak self] canResume in
            if canResume { self?.resume() } else { self?.hold() }
        }
    }

    #if DEBUG
        func waitUntilPrepared() async { await lifecycleTask?.value }

        /// Shows a call without a microphone or a model.
        func showPreview(phase: Phase, turns: [VoiceTurn]) {
            self.phase = phase
            self.turns = turns
            connectedAt = Date()
            // `start()` leaves a running call alone.
            isCallActive = true
            Task { [level] in
                for step in 0..<3_000 {
                    level.set(rms: 0.06 * abs(sinf(Float(step) * 0.35)))
                    try? await Task.sleep(for: .milliseconds(60))
                }
            }
        }
    #endif

    // MARK: - Call lifecycle

    func start() {
        guard !isCallActive else { return }
        isCallActive = true
        unloadTask?.cancel()
        onStart()
        turns = []
        connectedAt = nil
        isMuted = false
        callID = UUID()
        isAway = false
        historyStart = 0
        failuresInRow = 0
        unanswered = nil
        restoreVariant = nil
        restoreWasReady = false
        preferences = loadPreferences()
        speaker.persona = preferences.persona
        speaker.speed = preferences.speed
        listener.patience = preferences.patience
        toolsEnabled = chat.networkToolsEnabled
        instructions = VoicePrompt.instructions(
            language: preferences.language, toolsEnabled: toolsEnabled,
            searchEnabled: chat.searchConfiguration.isConfigured)
        beginPreparation()
    }

    /// Ends the call, releases the microphone and the voice session, returns
    /// the chat to the model it used before the call and keeps the transcript.
    func end() {
        guard isCallActive else { return }
        isCallActive = false
        callToken = UUID()
        lifecycleTask?.cancel()
        lifecycleTask = nil
        // A sentence cut in half is no use in the saved chat.
        if isAnswering { turns[turns.count - 1].tail = "" }
        unanswered = nil
        stopEverything()
        phase = .idle
        keepTranscript()
        let engine = chat.engine
        Task { await engine.resetVoiceSession() }
        if !preparationRunning {
            restoreModelIfNeeded()
        }
        unloadLater()
    }

    func retry() {
        guard isCallActive, phase.isFailed else { return }
        stopEverything()
        failuresInRow = 0
        beginPreparation()
    }

    /// Silences the call without ending it: the sound belongs to someone else,
    /// or the app has left the screen.
    func hold() {
        guard isCallActive, [.listening, .thinking, .speaking].contains(phase) else { return }
        if isAnswering, let last = turns.last {
            if last.heardCount == 0 {
                unanswered = last.user
                turns.removeLast()
            } else {
                turns[turns.count - 1].isInterrupted = !last.unheard.isEmpty
            }
        }
        stopEverything()
        // The answer cut short here did not fail by itself.
        failuresInRow = 0
        phase = .onHold
    }

    /// The app went to the background, where iOS allows no work on the GPU, or
    /// came back.
    func setAway(_ isAway: Bool) {
        self.isAway = isAway
        guard isCallActive else { return }
        if !isAway {
            resume()
        } else if phase == .preparing {
            end()
        } else {
            hold()
            // iOS may close the app while the call waits.
            keepTranscript()
        }
    }

    /// Writes what was said so far to the chat of this call.
    func keepTranscript() {
        guard preferences.savesCalls, let connectedAt else { return }
        chat.saveCall(turns, id: callID, startedAt: connectedAt)
    }

    func resume() {
        guard isCallActive, phase == .onHold, !isAway else { return }
        do {
            try beginListening()
            if let question = unanswered {
                unanswered = nil
                ask(question)
            }
        } catch {
            AppLog.voice.error("The call did not resume: \(error, privacy: .public)")
            stopEverything()
            phase = .onHold
        }
    }

    func setMuted(_ isMuted: Bool) {
        guard self.isMuted != isMuted else { return }
        self.isMuted = isMuted
        if isMuted {
            partialUserText = ""
            phrasePrefix = ""
            dropDraft()
            if isAnswerSuspended { resumeAnswer() }
        }
        updateHearing()
    }

    func fail(_ error: Error) {
        stopEverything()
        phase = .failed(error.localizedDescription)
    }

    /// Stops listening, writing and speaking. The turns stay.
    private func stopEverything() {
        listener.stop()
        cancelAnswer()
        audio.stop()
        partialUserText = ""
        phrasePrefix = ""
        preparationDetail = nil
        preparationProgress = nil
        voiceNotice = nil
    }

    private func beginPreparation() {
        let token = UUID()
        callToken = token
        phase = .preparing
        preparationRunning = true
        lifecycleTask?.cancel()
        lifecycleTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.prepare(token: token)
                if self.isCurrent(token) { try self.beginListening() }
            } catch is CancellationError {
            } catch {
                if self.isCurrent(token) { self.fail(error) }
            }
            self.preparationRunning = false
            if self.callToken != token {
                // The call ended while the model or speech assets were loading.
                self.restoreModelIfNeeded()
            }
        }
    }

    func isCurrent(_ token: UUID) -> Bool { callToken == token && isCallActive }

    private func beginListening() throws {
        guard let transcriber = recognizer.transcriber else {
            throw VoiceRecognizerError.unavailable
        }
        try audio.start()
        listener.start(transcriber: transcriber, activity: recognizer.activity)
        voiceNotice = speaker.notice
        connectedAt = connectedAt ?? Date()
        phase = .listening
        updateHearing()
    }

    // MARK: - Memory

    /// Drops the voice weights held in memory after the call so their files
    /// can be removed from Storage. Ignored while a call is active.
    func unloadVoiceModel(_ model: VoiceModel) {
        guard !isCallActive, !preparationRunning else { return }
        switch model {
        case .speechRecognition: recognizer.unload()
        case .synthesis: speaker.unload()
        }
    }

    /// The next call opens at once if it comes soon; later the weights only
    /// take memory from the chat.
    private func unloadLater() {
        #if os(iOS)
            let delay = Duration.seconds(120)
        #else
            let delay = Duration.seconds(600)
        #endif
        unloadTask?.cancel()
        unloadTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            VoiceModel.allCases.forEach { self?.unloadVoiceModel($0) }
        }
    }
}
