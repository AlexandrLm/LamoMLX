import AVFAudio
import Foundation

/// The loudness of a recording for drawing it: one value from 0 to 1 for each
/// even part of the file.
nonisolated enum AudioLevels {
    static let count = 180

    @concurrent
    static func read(_ url: URL, count: Int = count) async throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let total = Int(file.length)
        let frames = AVAudioFrameCount(max(1, total / count))
        guard total > 0, count > 0,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: frames)
        else { return [] }

        var levels: [Float] = []
        while levels.count < count, file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: frames)
            guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { break }
            let part = UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength))
            let power = part.reduce(Float(0)) { $0 + $1 * $1 } / Float(part.count)
            levels.append(power.squareRoot())
        }
        return normalized(levels)
    }

    /// Speech is mostly quiet with loud peaks, so the root lifts the middle.
    static func normalized(_ levels: [Float]) -> [Float] {
        guard let peak = levels.max(), peak > 0.0005 else {
            return levels.map { _ in 0 }
        }
        return levels.map { ($0 / peak).squareRoot() }
    }
}
