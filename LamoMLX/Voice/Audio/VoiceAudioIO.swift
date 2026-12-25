import Foundation

/// The ears and the mouth of a call. `VoiceAudioEngine` is the real one; the
/// voice smoke test plays a recorded conversation through a silent one.
@MainActor
protocol VoiceAudioIO: AnyObject {
    var isRunning: Bool { get }
    /// True when the model's own voice is subtracted from the microphone.
    var echoCancellationEnabled: Bool { get }
    /// How loud the caller and the model are right now.
    var inputLevel: VoiceLevelMeter { get }
    var outputLevel: VoiceLevelMeter { get }
    /// The sound stopped by itself (a phone call, an unplugged headset that
    /// could not be replaced). `true` when it can go on.
    var onInterruption: ((_ canResume: Bool) -> Void)? { get set }

    func requestPermission() async -> Bool
    func start() throws
    func stop()

    /// Starts a fresh stream of microphone chunks and finishes the previous one.
    func beginDelivery() -> AsyncStream<VoicePCMChunk>
    func endDelivery()

    /// Returns when the samples have been heard; throws when cancelled. Time
    /// in `pausePlayback()` does not count.
    func play(samples: [Float], sampleRate: Int) async throws
    func pausePlayback()
    func resumePlayback()
    func stopPlayback()
    /// Quieter while it is not clear whether the caller speaks.
    func duckPlayback(_ isDucked: Bool)
}
