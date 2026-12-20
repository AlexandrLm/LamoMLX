import AVFAudio
import Accelerate
import Foundation

/// One 16 kHz mono Float32 microphone buffer and its RMS level.
nonisolated struct VoicePCMChunk: Sendable {
    let samples: [Float]
    let rms: Float
}

/// Resamples microphone buffers to 16 kHz mono Float32 on the audio thread
/// and measures their RMS level for endpointing.
nonisolated final class VoiceAudioFeeder: @unchecked Sendable {
    static let sampleRate: Double = 16_000
    private let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private let converter: AVAudioConverter?
    private var isActive = true

    init?(inputFormat: AVAudioFormat) {
        guard
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: Self.sampleRate,
                channels: 1,
                interleaved: false)
        else { return nil }
        let converter: AVAudioConverter?
        if inputFormat == outputFormat {
            converter = nil
        } else if let created = AVAudioConverter(from: inputFormat, to: outputFormat) {
            converter = created
        } else {
            return nil
        }
        self.inputFormat = inputFormat
        self.outputFormat = outputFormat
        self.converter = converter
    }

    func stop() {
        isActive = false
    }

    func chunk(from buffer: AVReadOnlyAudioPCMBuffer) -> VoicePCMChunk? {
        guard isActive else { return nil }
        if converter == nil {
            return makeChunk(from: buffer)
        }
        let mutable = AVAudioPCMBuffer(copying: buffer)
        guard let converted = convert(mutable) else { return nil }
        return makeChunk(from: converted)
    }

    private func makeChunk(from buffer: AVAudioPCMBuffer) -> VoicePCMChunk? {
        let count = Int(buffer.frameLength)
        guard count > 0, let channel = buffer.floatChannelData?[0] else { return nil }
        var rms: Float = 0
        vDSP_rmsqv(channel, 1, &rms, vDSP_Length(count))
        let samples = Array(UnsafeBufferPointer(start: channel, count: count))
        return VoicePCMChunk(samples: samples, rms: rms)
    }

    private func makeChunk(from buffer: AVReadOnlyAudioPCMBuffer) -> VoicePCMChunk? {
        guard case .float(let channel) = buffer.channelData(0) else { return nil }
        let count = channel.count
        guard count > 0 else { return nil }
        var rms: Float = 0
        var samples: [Float] = []
        channel.withUnsafeBufferPointer { pointer in
            guard let base = pointer.baseAddress else { return }
            vDSP_rmsqv(base, 1, &rms, vDSP_Length(pointer.count))
            samples = Array(pointer)
        }
        guard !samples.isEmpty else { return nil }
        return VoicePCMChunk(samples: samples, rms: rms)
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
        let ratio = outputFormat.sampleRate / max(inputFormat.sampleRate, 1)
        let capacity =
            AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard
            let output = AVAudioPCMBuffer(
                pcmFormat: outputFormat, frameCapacity: capacity)
        else { return nil }
        var error: NSError?
        var supplied = false
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard error == nil, status == .haveData || status == .inputRanDry else {
            return nil
        }
        return output
    }
}

/// Thread-safe bridge from the audio tap to the current listening session.
nonisolated final class VoiceChunkRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<VoicePCMChunk>.Continuation?

    func set(_ newValue: AsyncStream<VoicePCMChunk>.Continuation?) {
        lock.lock()
        let old = continuation
        continuation = newValue
        lock.unlock()
        old?.finish()
    }

    func yield(_ chunk: VoicePCMChunk) {
        lock.lock()
        let current = continuation
        lock.unlock()
        current?.yield(chunk)
    }
}

private enum VoiceAudioEngineError: Error {
    case notRunning
    case unsupportedFormat
}

/// Shared audio engine for a call. Microphone capture and the neural voice
/// play through the same engine with voice processing enabled, so the echo
/// canceller can subtract the model's own speech from the microphone input.
/// That lets the user interrupt the model by talking (barge-in).
@MainActor
final class VoiceAudioEngine {
    private let relay = VoiceChunkRelay()
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var feeder: VoiceAudioFeeder?
    private var hasTap = false
    private var activePlaybackID: UUID?

    /// True when the platform enabled voice processing (echo cancellation).
    private(set) var echoCancellationEnabled = false

    private static let playbackSampleRate: Double = 44_100
    private static let playbackFormat: AVAudioFormat? = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 44_100,
        channels: 1,
        interleaved: false)

    var isRunning: Bool { engine?.isRunning ?? false }

    /// Builds the audio graph, enables voice processing and starts input.
    func start() throws {
        if let engine, engine.isRunning { return }
        stop()

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        // Attach the playback graph before enabling voice processing so the
        // echo canceller receives the player's output as its reference.
        guard let format = Self.playbackFormat else {
            throw VoiceRecognizerError.unsupportedAudio
        }
        do {
            try engine.connectNode(player, to: engine.mainMixerNode, format: format)
        } catch {
            throw VoiceRecognizerError.failed(error.localizedDescription)
        }

        let input = engine.inputNode
        do {
            try input.setVoiceProcessingEnabled(true)
            echoCancellationEnabled = true
        } catch {
            echoCancellationEnabled = false
        }
        let hardwareFormat = input.outputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            throw VoiceRecognizerError.noMicrophone
        }
        guard let feeder = VoiceAudioFeeder(inputFormat: hardwareFormat) else {
            throw VoiceRecognizerError.unsupportedAudio
        }
        // The new tap API accepts buffers of 100–400 ms.
        let tapBufferSize = AVAudioFrameCount((hardwareFormat.sampleRate * 0.1).rounded())
        do {
            try input.installAudioTap(
                onBus: 0, bufferSize: tapBufferSize, format: hardwareFormat,
                tapProvider: Self.makeTapProvider(feeder: feeder, relay: relay))
        } catch {
            throw VoiceRecognizerError.failed(error.localizedDescription)
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            echoCancellationEnabled = false
            throw VoiceRecognizerError.failed(error.localizedDescription)
        }
        self.engine = engine
        self.player = player
        self.feeder = feeder
        hasTap = true
    }

    /// Stops the engine and releases microphone and playback resources.
    func stop() {
        relay.set(nil)
        activePlaybackID = nil
        player?.stop()
        if let engine {
            if hasTap {
                engine.inputNode.removeTap(onBus: 0)
            }
            engine.stop()
        }
        engine = nil
        player = nil
        feeder?.stop()
        feeder = nil
        hasTap = false
        echoCancellationEnabled = false
    }

    /// Starts a fresh chunk delivery for one listening session. A previous
    /// delivery is finished so its consumer task stops.
    func beginDelivery() -> AsyncStream<VoicePCMChunk> {
        let (stream, continuation) = AsyncStream.makeStream(of: VoicePCMChunk.self)
        relay.set(continuation)
        return stream
    }

    /// Stops delivering microphone chunks without stopping the engine, so
    /// playback can continue or another delivery can start.
    func endDelivery() {
        relay.set(nil)
    }

    /// Schedules mono 44.1 kHz PCM on the shared player node and waits until
    /// it finishes or the caller cancels or calls `stopPlayback()`.
    func play(samples: [Float], sampleRate: Int) async throws {
        guard !samples.isEmpty else { return }
        stopPlayback()
        guard let engine, engine.isRunning, let player else {
            throw VoiceAudioEngineError.notRunning
        }
        guard
            sampleRate == Int(Self.playbackSampleRate),
            let format = Self.playbackFormat,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { throw VoiceAudioEngineError.unsupportedFormat }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress, let channel = buffer.floatChannelData?[0]
            else { return }
            channel.update(from: base, count: samples.count)
        }

        let id = UUID()
        activePlaybackID = id
        Self.scheduleBuffer(buffer, on: player, owner: self, id: id)
        do {
            try player.playAudio()
        } catch {
            activePlaybackID = nil
            throw VoiceRecognizerError.failed(error.localizedDescription)
        }
        while activePlaybackID == id {
            try Task.checkCancellation()
            guard engine.isRunning else {
                activePlaybackID = nil
                throw VoiceAudioEngineError.notRunning
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func stopPlayback() {
        activePlaybackID = nil
        player?.stop()
    }

    private func playbackDidFinish(_ id: UUID) {
        guard activePlaybackID == id else { return }
        activePlaybackID = nil
    }

    /// Builds the completion callback outside the main actor: the player
    /// invokes it on an audio thread, so a closure formed on the main actor
    /// could trap there under the project's default isolation.
    nonisolated private static func scheduleBuffer(
        _ buffer: AVAudioPCMBuffer,
        on player: AVAudioPlayerNode,
        owner: VoiceAudioEngine,
        id: UUID
    ) {
        player.scheduleBuffer(
            buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack
        ) { [weak owner] _ in
            Task { @MainActor [weak owner] in
                owner?.playbackDidFinish(id)
            }
        }
    }

    nonisolated private static func makeTapProvider(
        feeder: VoiceAudioFeeder,
        relay: VoiceChunkRelay
    ) -> @Sendable (AVReadOnlyAudioPCMBuffer, AVAudioTime) -> Void {
        { buffer, _ in
            if let chunk = feeder.chunk(from: buffer) {
                relay.yield(chunk)
            }
        }
    }
}
