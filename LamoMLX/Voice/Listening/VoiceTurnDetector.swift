import Accelerate
import Foundation

/// Decides when the caller starts, pauses and finishes speaking.
///
/// Two sources: the loudness of 20 ms frames against the noise of the room is
/// quick but takes a knock for speech; the speech probability of a small
/// network is reliable but covers the last quarter of a second. Speech needs
/// both, so its end is known to a frame even in a noisy room.
nonisolated struct VoiceTurnDetector {
    enum Event: Equatable {
        /// Something loud: not known yet whether it is speech.
        case sound
        /// The sound was not speech.
        case falseAlarm
        case started
        /// A pause inside or after a phrase.
        case paused
        /// The caller went on after the pause.
        case resumed
        case ended
    }

    static let frameLength = 320
    static let frameDuration = 0.02

    /// How much speech is needed to believe it. More while the model talks:
    /// a wrong guess would stop its answer.
    static let onset = 0.12
    static let onsetOverPlayback = 0.24
    static let pause = 0.34
    /// Speech probability that starts and that keeps an utterance.
    static let startProbability: Float = 0.6
    static let keepProbability: Float = 0.35

    /// Silence that ends the utterance; the listener changes it by what was said.
    var endSilence = 0.9
    var isOverPlayback = false

    private(set) var isSpeaking = false
    private var isPaused = false
    private var isAlarmed = false
    private var voiced = 0.0
    private var silence = 0.0
    /// Loudness of the room without the caller.
    private(set) var noiseFloor: Float = 0.002

    static func loudness(of samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: frameLength).map { start in
            let frame = samples[start..<min(start + frameLength, samples.count)]
            return vDSP.rootMeanSquare(Array(frame))
        }
    }

    /// `speech` is nil when the network is not available: loudness decides alone.
    mutating func add(frames: [Float], speech: Float?) -> [Event] {
        var events: [Event] = []
        let probability = speech ?? 1
        // Without the network a voice cannot be told from the room, so the
        // room is learned slowly: a phrase is over before it counts as noise.
        updateFloor(
            frames, isSpeech: (speech ?? 0) >= Self.keepProbability || isSpeaking,
            rise: speech == nil ? 0.02 : 0.15)
        // The network is trusted with quiet voices; alone, loudness needs a margin.
        let threshold = speech == nil ? max(0.012, noiseFloor * 3.5) : max(0.0025, noiseFloor * 2)

        for frame in frames {
            let isLoud = frame >= threshold
            if isSpeaking {
                let isVoiced = isLoud && probability >= Self.keepProbability
                if let event = continueSpeech(isVoiced: isVoiced) { events.append(event) }
            } else {
                events += waitForSpeech(isLoud: isLoud, probability: probability)
            }
        }
        return events
    }

    /// Forgets the utterance but not the noise of the room.
    mutating func reset() {
        isSpeaking = false
        isPaused = false
        isAlarmed = false
        voiced = 0
        silence = 0
    }

    private mutating func waitForSpeech(isLoud: Bool, probability: Float) -> [Event] {
        if isLoud {
            voiced += Self.frameDuration
            silence = 0
        } else {
            silence += Self.frameDuration
            // Short gaps between syllables do not count as silence. A single
            // short word is over before the network has heard enough of it.
            if silence > (isAlarmed ? 0.3 : 0.16) { voiced = 0 }
        }
        let needed = isOverPlayback ? Self.onsetOverPlayback : Self.onset
        if voiced >= needed, probability >= Self.startProbability {
            isSpeaking = true
            isPaused = false
            isAlarmed = false
            silence = 0
            return [.started]
        }
        if !isAlarmed, voiced >= 0.08, probability >= Self.keepProbability {
            isAlarmed = true
            return [.sound]
        }
        if isAlarmed, voiced == 0 {
            isAlarmed = false
            return [.falseAlarm]
        }
        return []
    }

    private mutating func continueSpeech(isVoiced: Bool) -> Event? {
        if isVoiced {
            silence = 0
            voiced += Self.frameDuration
            guard isPaused, voiced >= 0.06 else { return nil }
            isPaused = false
            return .resumed
        }
        silence += Self.frameDuration
        if silence >= endSilence, isPaused {
            reset()
            return .ended
        }
        if !isPaused, silence >= Self.pause {
            isPaused = true
            voiced = 0
            return .paused
        }
        if isPaused, silence > 0.16 { voiced = 0 }
        return nil
    }

    private mutating func updateFloor(_ frames: [Float], isSpeech: Bool, rise: Float) {
        guard !frames.isEmpty else { return }
        let quietest = frames.min() ?? 0
        if quietest < noiseFloor {
            noiseFloor += (quietest - noiseFloor) * 0.4
        } else if !isSpeech {
            let mean = frames.reduce(0, +) / Float(frames.count)
            noiseFloor += (mean - noiseFloor) * rise
        }
        noiseFloor = min(max(noiseFloor, 0.0003), 0.08)
    }
}
