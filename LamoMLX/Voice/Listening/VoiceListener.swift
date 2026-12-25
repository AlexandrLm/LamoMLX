import Foundation
import os

/// Follows the microphone for the whole call: finds where the caller starts,
/// pauses and stops, and has the speech in between transcribed. It listens
/// while the model thinks and talks as well, so nothing said is lost.
@MainActor
final class VoiceListener {
    enum Event: Equatable {
        /// Something loud over the answer; may turn out to be a knock.
        case sound
        case falseAlarm
        case started
        /// The text so far, while the caller speaks.
        case partial(String)
        /// Everything said so far. The caller may go on.
        case paused(String)
        case resumed
        case ended(String)
        /// Recognition does not work any more.
        case failed(String)
    }

    var onEvent: (Event) -> Void = { _ in }
    /// The model is talking: it takes more to be believed.
    var isOverPlayback = false
    var patience = VoiceEndpoint.Patience.normal
    /// Hears nothing: the caller muted the microphone, or the device cannot
    /// tell the model's voice from the caller's.
    var isDeaf = false {
        didSet { if isDeaf, !oldValue { forget() } }
    }

    private let audio: any VoiceAudioIO
    private var worker: Task<Void, Never>?
    private var detector = VoiceTurnDetector()

    private var transcriber: (any VoiceTranscribing)?
    private var isPhraseOpen = false
    /// Sound before the caller was noticed: holds the first consonant.
    private var recent: [Float] = []
    /// Not yet handed to the recognizer.
    private var pending: [Float] = []
    /// The open phrase, for the live text.
    private var phrase: [Float] = []
    private var previewedCount = 0
    private var previewTask: Task<Void, Never>?
    private var parts: [String] = []
    /// A phrase in which no words were found: "Привет!" alone may be too short
    /// for that, and is clear together with what follows.
    private var unclear: [Float] = []
    private var failures = 0
    private var utterance = 0

    private static let rate = Int(VoiceAudioFeeder.sampleRate)
    private static let recentCount = rate * 3 / 2
    private static let batch = rate / 5
    private static let longestUnclear = rate * 4
    private static let previewStep = rate * 6 / 10
    private static let previewLimit = rate * 8
    /// Someone left the phone next to a radio.
    private static let longestPhrase = rate * 60

    init(audio: any VoiceAudioIO) { self.audio = audio }

    func start(transcriber: any VoiceTranscribing, activity: (any VoiceActivityDetecting)?) {
        stop()
        self.transcriber = transcriber
        failures = 0
        detector = VoiceTurnDetector()
        let stream = audio.beginDelivery()
        worker = Task { [weak self] in
            await transcriber.begin()
            await activity?.reset()
            for await chunk in stream {
                guard let self, !Task.isCancelled else { return }
                guard !self.isDeaf else { continue }
                let speech = await activity?.probability(adding: chunk.samples)
                await self.hear(chunk.samples, speech: speech)
            }
        }
    }

    func stop() {
        worker?.cancel()
        worker = nil
        audio.endDelivery()
        forget()
        transcriber = nil
    }

    // MARK: - Hearing

    private func hear(_ samples: [Float], speech: Float?) async {
        if isPhraseOpen {
            phrase += samples
            pending += samples
        } else {
            recent += samples
            let extra = recent.count - Self.recentCount
            if extra > 0 { recent.removeFirst(extra) }
        }

        detector.isOverPlayback = isOverPlayback
        let events = detector.add(frames: VoiceTurnDetector.loudness(of: samples), speech: speech)
        for event in events {
            switch event {
            case .sound: onEvent(.sound)
            case .falseAlarm: onEvent(.falseAlarm)
            case .started: openPhrase(isNew: true)
            case .resumed: openPhrase(isNew: false)
            case .paused: await closePhrase()
            case .ended: await end()
            }
        }

        guard isPhraseOpen else { return }
        if pending.count >= Self.batch { await feed() }
        if phrase.count > Self.longestPhrase {
            await closePhrase()
            await end()
        }
        showPreview()
    }

    private func openPhrase(isNew: Bool) {
        if isNew { parts = [] }
        isPhraseOpen = true
        phrase = unclear + recent
        pending = phrase
        unclear = []
        recent = []
        previewedCount = 0
        onEvent(isNew ? .started : .resumed)
    }

    private func end() async {
        let text = VoiceTranscript.join(parts)
        forget()
        await transcriber?.begin()
        onEvent(.ended(text))
    }

    private func feed() async {
        let samples = pending
        pending = []
        do {
            try await transcriber?.add(samples)
        } catch {
            await recover(from: error)
        }
    }

    private func closePhrase() async {
        guard isPhraseOpen, let transcriber else { return }
        isPhraseOpen = false
        previewTask?.cancel()
        previewTask = nil
        let current = utterance
        let samples = pending
        let spoken = phrase
        pending = []
        phrase = []
        do {
            if !samples.isEmpty { try await transcriber.add(samples) }
            let text = try await transcriber.finishPhrase()
            guard current == utterance else { return }
            failures = 0
            if text.isEmpty, spoken.count <= Self.longestUnclear {
                unclear = spoken
                await transcriber.begin()
                guard current == utterance else { return }
            }
            parts.append(text)
            let whole = VoiceTranscript.join(parts)
            detector.endSilence = VoiceEndpoint.silence(after: whole, patience: patience)
            onEvent(.paused(whole))
        } catch {
            await recover(from: error)
        }
    }

    /// One bad phrase is not the end of a call.
    private func recover(from error: Error) async {
        guard !(error is CancellationError), !Task.isCancelled else { return }
        AppLog.voice.error("Recognition failed: \(error, privacy: .public)")
        failures += 1
        forget()
        await transcriber?.begin()
        if failures >= 3 {
            onEvent(.failed(error.localizedDescription))
        } else {
            onEvent(.ended(""))
        }
    }

    /// Drops the open utterance.
    private func forget() {
        utterance &+= 1
        detector.reset()
        isPhraseOpen = false
        previewTask?.cancel()
        previewTask = nil
        parts = []
        unclear = []
        pending = []
        phrase = []
        recent = []
        previewedCount = 0
    }

    // MARK: - Live text

    private func showPreview() {
        guard previewTask == nil, let transcriber,
            phrase.count - previewedCount >= Self.previewStep
        else { return }
        previewedCount = phrase.count
        let isShort = phrase.count <= Self.previewLimit
        let samples = isShort ? phrase : []
        let before = parts
        let current = utterance
        previewTask = Task { [weak self] in
            let text = isShort
                ? try? await transcriber.preview(samples) : await transcriber.partial()
            guard let self, !Task.isCancelled, current == self.utterance else { return }
            self.previewTask = nil
            guard let text, !text.isEmpty, self.isPhraseOpen else { return }
            self.onEvent(.partial(VoiceTranscript.join(before + [text])))
        }
    }
}
