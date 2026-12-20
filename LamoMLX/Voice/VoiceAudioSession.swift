import AVFAudio
import Foundation

/// Audio session for a live call: the model's voice plays through the speaker
/// while the microphone stays available for the next turn.
enum VoiceAudioSession {
    static func activate() throws {
        #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.defaultToSpeaker, .allowBluetoothHFP])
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
