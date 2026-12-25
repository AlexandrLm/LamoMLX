import CoreML
import FluidAudio
import Foundation
import os

/// Tells speech from other sounds.
nonisolated protocol VoiceActivityDetecting: Sendable {
    /// Probability of speech in the last quarter of a second.
    func probability(adding samples: [Float]) async -> Float?
    func reset() async
}

/// Silero VAD, about 1 MB. The network reads 256 ms at a time; looking at an
/// overlapping window with every new chunk answers sooner than waiting for a
/// full one.
actor SileroActivityDetector: VoiceActivityDetecting {
    private let manager: VadManager
    private var window: [Float] = []
    private var received = 0
    /// Memory of the network after each window, by the sample it ended on.
    private var states: [(end: Int, state: VadState)] = []

    init(directory: URL) async throws {
        manager = try await VadManager(
            config: VadConfig(defaultThreshold: 0.5), modelDirectory: directory)
    }

    func probability(adding samples: [Float]) async -> Float? {
        window.append(contentsOf: samples)
        received += samples.count
        let size = VadManager.chunkSize
        if window.count > size { window.removeFirst(window.count - size) }
        guard window.count == size else { return 0 }

        let start = received - size
        while states.count > 1, states[1].end <= start { states.removeFirst() }
        let past = states.first.flatMap { $0.end <= start ? $0.state : nil } ?? .initial()
        let end = received
        do {
            let result = try await manager.processStreamingChunk(
                window, state: VadStreamState(modelState: past))
            states.append((end, result.state.modelState))
            return result.probability
        } catch {
            AppLog.voice.error("Speech detection failed: \(error, privacy: .public)")
            return nil
        }
    }

    func reset() {
        window.removeAll(keepingCapacity: true)
        states.removeAll()
        received = 0
    }
}
