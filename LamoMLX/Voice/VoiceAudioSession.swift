import AVFAudio
import Foundation

/// Audio session for a live call: the model's voice plays through the speaker
/// while the microphone stays available for the next turn. Voice chat mode
/// turns on the system echo cancellation used for voice barge-in.
enum VoiceAudioSession {
    static func activate() throws {
        #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.defaultToSpeaker])
            try session.setActive(true)
        #endif
    }

    static func deactivate() {
        #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(
                false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
