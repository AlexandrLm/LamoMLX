import AVFAudio
import Accelerate
import Foundation
import os

/// Shared audio engine for a call. Microphone capture and the neural voice
/// play through the same engine with voice processing enabled, so the echo
/// canceller can subtract the model's own speech from the microphone input.
/// That lets the user interrupt the model by talking (barge-in).
///
/// A headset that is connected or taken off stops the engine; it is built
/// again on the new device and the sentence goes on from where it was.
@MainActor
final class VoiceAudioEngine: VoiceAudioIO {
    enum Failure: Error {
        case notRunning
        case unsupportedFormat
    }

    let inputLevel = VoiceLevelMeter()
    let outputLevel = VoiceLevelMeter()
    var onInterruption: ((_ canResume: Bool) -> Void)?

    /// True when the platform enabled voice processing (echo cancellation).
    private(set) var echoCancellationEnabled = false
    private(set) var isRunning = false

    private let relay = VoiceChunkRelay()
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var feeder: VoiceAudioFeeder?
    private var isObserving = false
    private var rebuilds: [Date] = []

    private var playback: Playback?
    private var meterTask: Task<Void, Never>?
    private var isPaused = false
    private var isDucked = false

    /// A sentence that is being heard.
    private struct Playback {
        let id: UUID
        let samples: [Float]
        /// Loudness of every 1/30 s, for the picture.
        let envelope: [Float]
        let finished: CheckedContinuation<Void, any Error>
        /// Heard before the last pause or rebuild, in seconds.
        var heard = 0.0
        var resumedAt: Date?

        var position: Double {
            heard + (resumedAt.map { Date().timeIntervalSince($0) } ?? 0)
        }
    }

    private static let playbackSampleRate: Double = 44_100
    private static let playbackFormat: AVAudioFormat? = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: playbackSampleRate,
        channels: 1,
        interleaved: false)

    func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    // MARK: - Engine

    /// Builds the audio graph, enables voice processing and starts input.
    func start() throws {
        guard !isRunning else { return }
        stop()
        do {
            try VoiceAudioSession.activate()
            try build()
        } catch {
            stop()
            throw error
        }
        isRunning = true
        rebuilds = []
        observe()
    }

    /// Stops the engine and releases microphone and playback resources.
    func stop() {
        let wasRunning = isRunning
        isRunning = false
        relay.set(nil)
        stopPlayback()
        tearDown()
        inputLevel.set(rms: 0)
        if wasRunning { VoiceAudioSession.deactivate() }
    }

    private func build() throws {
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
            // Music of other apps stays audible instead of almost vanishing.
            input.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                    enableAdvancedDucking: false, duckingLevel: .min)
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
                tapProvider: Self.makeTapProvider(feeder: feeder, relay: relay, meter: inputLevel))
        } catch {
            throw VoiceRecognizerError.failed(error.localizedDescription)
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            throw VoiceRecognizerError.failed(error.localizedDescription)
        }
        player.volume = isDucked ? Self.duckedVolume : 1
        self.engine = engine
        self.player = player
        self.feeder = feeder
    }

    private func tearDown() {
        feeder?.stop()
        feeder = nil
        player?.stop()
        player = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        echoCancellationEnabled = false
    }

    // MARK: - Changes from outside

    /// Once and for good: a call on hold still waits for the end of the
    /// interruption, and there is one engine per process.
    private func observe() {
        guard !isObserving else { return }
        isObserving = true
        let center = NotificationCenter.default
        // The handler only hops: the engine must not be released inside it.
        _ = center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.rebuildIfStopped() }
        }
        #if os(iOS)
            _ = center.addObserver(
                forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
            ) { [weak self] note in
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                    .flatMap(AVAudioSession.InterruptionType.init)
                let isOver = type == .ended
                Task { @MainActor [weak self] in self?.interrupted(isOver: isOver) }
            }
            _ = center.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification, object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.rebuildIfStopped(always: true) }
            }
        #endif
    }

    /// Another device has another sample rate: the graph is built anew.
    private func rebuildIfStopped(always: Bool = false) {
        guard isRunning, always || engine?.isRunning != true else { return }
        rebuilds = rebuilds.filter { Date().timeIntervalSince($0) < 10 } + [Date()]
        pauseClock()
        tearDown()
        do {
            guard rebuilds.count <= 6 else { throw Failure.notRunning }
            try VoiceAudioSession.activate()
            try build()
            if playback != nil, !isPaused { try schedule() }
        } catch {
            AppLog.voice.error("Audio did not restart: \(error, privacy: .public)")
            interrupted(isOver: false)
        }
    }

    /// A phone call takes the microphone; the call is on hold until it ends.
    private func interrupted(isOver: Bool) {
        if isOver {
            onInterruption?(true)
        } else if isRunning {
            stop()
            onInterruption?(false)
        }
    }

    // MARK: - Microphone

    func beginDelivery() -> AsyncStream<VoicePCMChunk> {
        let (stream, continuation) = AsyncStream.makeStream(of: VoicePCMChunk.self)
        relay.set(continuation)
        return stream
    }

    func endDelivery() {
        relay.set(nil)
    }

    // MARK: - Playback

    func play(samples: [Float], sampleRate: Int) async throws {
        guard !samples.isEmpty else { return }
        guard sampleRate == Int(Self.playbackSampleRate) else { throw Failure.unsupportedFormat }
        guard isRunning else { throw Failure.notRunning }
        let id = UUID()
        let envelope = Self.envelope(of: samples)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                finishPlayback(throwing: CancellationError())
                playback = Playback(
                    id: id, samples: samples, envelope: envelope, finished: continuation)
                do {
                    if !isPaused { try schedule() }
                } catch {
                    finishPlayback(throwing: error)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.playback?.id == id else { return }
                self?.stopPlayback()
            }
        }
    }

    func pausePlayback() {
        guard !isPaused else { return }
        isPaused = true
        pauseClock()
        player?.stop()
    }

    func resumePlayback() {
        guard isPaused else { return }
        isPaused = false
        guard playback != nil else { return }
        do {
            try schedule()
        } catch {
            finishPlayback(throwing: error)
        }
    }

    func stopPlayback() {
        isPaused = false
        duckPlayback(false)
        finishPlayback(throwing: CancellationError())
        player?.stop()
    }

    func duckPlayback(_ isDucked: Bool) {
        self.isDucked = isDucked
        player?.volume = isDucked ? Self.duckedVolume : 1
    }

    private static let duckedVolume: Float = 0.25

    /// Plays what is left of the sentence.
    private func schedule() throws {
        guard let playback, let player, engine?.isRunning == true else { throw Failure.notRunning }
        let start = min(Int(playback.heard * Self.playbackSampleRate), playback.samples.count)
        let rest = playback.samples[start...]
        guard let format = Self.playbackFormat,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, rest.count))),
            let channel = buffer.floatChannelData?[0]
        else { throw Failure.unsupportedFormat }
        buffer.frameLength = AVAudioFrameCount(rest.count)
        rest.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: source.count) }
        }
        Self.scheduleBuffer(buffer, on: player, owner: self, id: playback.id, from: start)
        do {
            try player.playAudio()
        } catch {
            throw VoiceRecognizerError.failed(error.localizedDescription)
        }
        self.playback?.resumedAt = Date()
        startMeter()
    }

    private func pauseClock() {
        let heard = playback?.position ?? 0
        playback?.heard = heard
        playback?.resumedAt = nil
        outputLevel.set(rms: 0)
    }

    private func playbackDidFinish(_ id: UUID, from start: Int) {
        // Stopping the player for a pause also reports the buffer as played.
        guard let playback, playback.id == id, playback.resumedAt != nil,
            start == Int(playback.heard * Self.playbackSampleRate)
        else { return }
        finishPlayback(throwing: nil)
    }

    private func finishPlayback(throwing error: (any Error)?) {
        guard let finished = playback?.finished else { return }
        playback = nil
        meterTask?.cancel()
        meterTask = nil
        outputLevel.set(rms: 0)
        if let error { finished.resume(throwing: error) } else { finished.resume() }
    }

    private func startMeter() {
        guard meterTask == nil else { return }
        meterTask = Task { [weak self] in
            while !Task.isCancelled, let self {
                if let playback = self.playback, playback.resumedAt != nil {
                    let index = Int(playback.position / VoiceLevelMeter.step)
                    self.outputLevel.set(
                        rms: playback.envelope.indices.contains(index)
                            ? playback.envelope[index] : 0)
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    nonisolated static func envelope(of samples: [Float]) -> [Float] {
        let window = max(1, Int(44_100 * VoiceLevelMeter.step))
        return samples.withUnsafeBufferPointer { all in
            stride(from: 0, to: all.count, by: window).map { start in
                var rms: Float = 0
                let count = min(window, all.count - start)
                if let base = all.baseAddress { vDSP_rmsqv(base + start, 1, &rms, vDSP_Length(count)) }
                return rms
            }
        }
    }

    /// Builds the completion callback outside the main actor: the player
    /// invokes it on an audio thread, so a closure formed on the main actor
    /// could trap there under the project's default isolation.
    nonisolated private static func scheduleBuffer(
        _ buffer: AVAudioPCMBuffer,
        on player: AVAudioPlayerNode,
        owner: VoiceAudioEngine,
        id: UUID,
        from start: Int
    ) {
        player.scheduleBuffer(
            buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack
        ) { [weak owner] _ in
            Task { @MainActor [weak owner] in
                owner?.playbackDidFinish(id, from: start)
            }
        }
    }

    nonisolated private static func makeTapProvider(
        feeder: VoiceAudioFeeder,
        relay: VoiceChunkRelay,
        meter: VoiceLevelMeter
    ) -> @Sendable (AVReadOnlyAudioPCMBuffer, AVAudioTime) -> Void {
        { buffer, _ in
            guard let chunk = feeder.chunk(from: buffer) else { return }
            relay.yield(chunk)
            Task { @MainActor in meter.set(rms: chunk.rms) }
        }
    }
}
