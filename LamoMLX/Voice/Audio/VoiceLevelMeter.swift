import Foundation

/// Loudness of the caller and of the model for the picture on the screen.
/// Read by a drawing loop, so it is not observed.
@MainActor
final class VoiceLevelMeter {
    /// 0...1, newest last.
    private(set) var history = [Float](repeating: 0, count: VoiceLevelMeter.length)
    private var target: Float = 0
    private var current: Float = 0
    private var updated: TimeInterval = 0

    static let length = 48
    nonisolated static let step = 1.0 / 30

    /// Turns RMS into 0...1 the way loudness is heard.
    nonisolated static func loudness(_ rms: Float) -> Float {
        let decibels = 20 * log10(max(rms, 1e-6))
        return min(max((decibels + 52) / 36, 0), 1)
    }

    func set(rms: Float) { target = Self.loudness(rms) }

    /// Moves the history on to `time`: quick to rise, slow to fall.
    func advance(to time: TimeInterval) {
        guard time > updated else { return }
        let steps = min(Int((time - updated) / Self.step), Self.length)
        guard steps > 0 else { return }
        updated = steps == Self.length ? time : updated + Double(steps) * Self.step
        for _ in 0..<steps {
            current += (target - current) * (target > current ? 0.6 : 0.3)
            history.removeFirst()
            history.append(current)
        }
    }
}
