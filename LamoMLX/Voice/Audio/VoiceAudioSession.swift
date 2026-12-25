import AVFAudio
import Foundation
import os

/// Audio session for a live call: the model's voice plays through the speaker
/// or a connected headset while the microphone stays available for the next
/// turn. Voice chat mode turns on the system echo cancellation used for voice
/// barge-in.
enum VoiceAudioSession {
    static func activate() throws {
        #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
        #endif
    }

    /// A sample on the settings screen: heard even with the ringer off.
    static func activateForPlayback() throws {
        #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        #endif
    }

    static func deactivate() {
        #if os(iOS)
            do {
                try AVAudioSession.sharedInstance().setActive(
                    false, options: .notifyOthersOnDeactivation)
            } catch {
                AppLog.voice.error("Audio session stays active: \(error, privacy: .public)")
            }
        #endif
    }
}
