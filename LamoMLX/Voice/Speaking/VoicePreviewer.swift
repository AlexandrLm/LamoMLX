import Foundation
import Observation
import os

/// Lets a voice introduce itself on the settings screen. Holds its own copy of
/// the synthesizer only while that screen is open.
@MainActor
@Observable
final class VoicePreviewer {
    /// The voice being prepared or heard.
    private(set) var playing: VoicePersona?

    @ObservationIgnored private let speaker = VoiceSpeaker()
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Nothing is downloaded just to listen to a sample.
    var isAvailable: Bool { VoiceModel.synthesis.isDownloaded }

    func toggle(_ preferences: VoicePreferences) {
        let wasPlaying = playing
        stop()
        guard wasPlaying != preferences.persona, isAvailable else { return }
        playing = preferences.persona
        task = Task { [weak self] in await self?.play(preferences) }
    }

    func stop() {
        guard playing != nil else { return }
        playing = nil
        task?.cancel()
        task = nil
        speaker.stop()
        VoiceAudioSession.deactivate()
    }

    func close() {
        stop()
        speaker.unload()
    }

    private func play(_ preferences: VoicePreferences) async {
        let language = VoiceRecognizer.resolvedLanguageTag(for: preferences.language?.code)
        speaker.persona = preferences.persona
        speaker.speed = preferences.speed
        do {
            try await speaker.prepare(language: language) { _ in }
            try Task.checkCancellation()
            try VoiceAudioSession.activateForPlayback()
            speaker.enqueue(
                Self.sample(preferences.persona, language: language), language: language)
            speaker.finish { [weak self] in self?.stop() }
        } catch is CancellationError {
        } catch {
            AppLog.voice.error("Voice sample failed: \(error, privacy: .public)")
            stop()
        }
    }

    private static func sample(_ persona: VoicePersona, language: String) -> String {
        language.hasPrefix("ru")
            ? "Привет! Меня зовут \(persona.title). Спросите меня о чём угодно."
            : "Hi! This is how I sound. Ask me anything."
    }
}
