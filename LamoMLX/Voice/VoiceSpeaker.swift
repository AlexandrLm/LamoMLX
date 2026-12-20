import AVFAudio
import Foundation

/// Speaks a model answer aloud. The protocol keeps the call flow independent
/// of the synthesizer, so a neural TTS can replace the system voice later.
@MainActor
protocol VoiceSpeaking: AnyObject {
    func speak(_ text: String, language: String, completion: @escaping () -> Void)
    func stop()
}

/// Apple's system synthesizer: works offline, needs no download, and has
/// Russian and English voices on iOS and macOS. Enhanced or premium voices
/// installed on the device are picked automatically when available.
@MainActor
final class VoiceSpeaker: NSObject, VoiceSpeaking, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var completion: (() -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, language: String, completion: @escaping () -> Void) {
        stop()
        guard !text.isEmpty else {
            completion()
            return
        }
        self.completion = completion
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(for: language)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.preUtteranceDelay = 0
        utterance.postUtteranceDelay = 0
        synthesizer.speak(utterance)
    }

    func stop() {
        completion = nil
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    /// Highest-quality installed voice for the call language, or the system
    /// default for that language.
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
    // the stored completion.
    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in self.finish() }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in self.finish() }
    }

    private func finish() {
        let callback = completion
        completion = nil
        callback?()
    }
}
