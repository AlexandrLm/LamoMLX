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
            // Voice processing on a Mac reports several channels; the first
            // one is the voice.
            created.channelMap = [0]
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
