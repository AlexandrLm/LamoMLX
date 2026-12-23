import AVFAudio
import CoreML
import FluidAudio
import Foundation

/// Turns one line of the script into sound.
nonisolated protocol OverviewNarrating: Sendable {
    var sampleRate: Double { get }
    func samples(for text: String, speaker: AudioOverview.Speaker) async throws -> [Float]
}

/// Two Supertonic 3 voices: a woman hosts, a man narrates.
actor SupertonicNarrator: OverviewNarrating {
    nonisolated let sampleRate: Double = 44_100

    private let manager: Supertonic3Manager
    private let styles: [AudioOverview.Speaker: Supertonic3VoiceStyle]
    private let language: String

    /// Downloads what is missing; the caller has already asked about traffic.
    init(language: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        try VoiceTTSAssets.prepareDirectory()
        let root = VoiceTTSAssets.modelsRoot
        if !VoiceTTSAssets.hasAssets {
            let missing = ModelStorage.shortfall(
                needed: Int(VoiceTTSAssets.totalBytes),
                alreadyOnDisk: ModelStorage.allocatedBytes(in: VoiceTTSAssets.repoDirectory),
                available: ModelStorage.availableBytes(near: root))
            if missing != nil { throw AudioOverviewError.voiceUnavailable }
        }
        _ = try await Supertonic3ResourceDownloader.ensureModels(
            directory: root, veVariant: VoiceTTSAssets.vectorVariant,
            progressHandler: { progress($0.fractionCompleted) })
        try Task.checkCancellation()
        let host = try await Supertonic3ResourceDownloader.loadVoiceStyle(.f1, directory: root)
        let narrator = try await Supertonic3ResourceDownloader.loadVoiceStyle(.m1, directory: root)
        try Task.checkCancellation()
        let manager = Supertonic3Manager(
            directory: root, computeUnits: .cpuAndNeuralEngine,
            vectorEstimator: VoiceTTSAssets.vectorEstimator)
        try await manager.initialize()
        self.manager = manager
        self.language = VoiceSpeaker.supertonicLanguage(for: language)
        styles = [.host: host, .narrator: narrator]
    }

    func samples(for text: String, speaker: AudioOverview.Speaker) async throws -> [Float] {
        guard let style = styles[speaker] else { return [] }
        return try await manager.synthesize(text: text, language: language, style: style).samples
    }
}

/// Records the script into an AAC file sentence by sentence, so a long
/// overview never sits in memory whole.
nonisolated struct AudioOverviewRecorder: Sendable {
    static let sentencePause = 0.18
    static let linePause = 0.55

    let narrator: any OverviewNarrating
    var gate: GPUWorkGate = .shared

    /// Returns the lines with their times. `progress` receives 0...1.
    func record(
        _ lines: [AudioOverview.Line], to url: URL,
        progress: @Sendable (Double) async -> Void
    ) async throws -> (lines: [AudioOverview.Line], duration: Double) {
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: narrator.sampleRate, channels: 1,
                interleaved: false)
        else { throw AudioOverviewError.voiceUnavailable }
        let file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: narrator.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
            ])
        defer { file.close() }

        let total = max(1, lines.reduce(0) { $0 + $1.text.count })
        var done = 0
        var frames = 0
        var result = lines
        for index in lines.indices {
            result[index].start = Double(frames) / narrator.sampleRate
            let sentences = CitationVerifier.split(lines[index].text).map(\.text)
            for (number, sentence) in sentences.enumerated() {
                try Task.checkCancellation()
                let samples = try await synthesize(sentence, speaker: lines[index].speaker)
                let isLast = number == sentences.count - 1
                if isLast {
                    result[index].end = Double(frames + samples.count) / narrator.sampleRate
                }
                let pause = isLast ? Self.linePause : Self.sentencePause
                let silence = [Float](repeating: 0, count: Int(pause * narrator.sampleRate))
                frames += try Self.write(samples + silence, to: file, format: format)
                done += sentence.count
                await progress(min(1, Double(done) / Double(total)))
            }
        }
        return (result, Double(frames) / narrator.sampleRate)
    }

    /// The Neural Engine may refuse work in the background as well: a sentence
    /// that failed while the app was away is spoken again.
    private func synthesize(
        _ sentence: String, speaker: AudioOverview.Speaker
    ) async throws -> [Float] {
        while true {
            await gate.waitUntilResumed()
            try Task.checkCancellation()
            let suspensions = gate.suspensionCount
            do {
                return try await narrator.samples(for: sentence, speaker: speaker)
            } catch {
                try Task.checkCancellation()
                guard gate.suspensionCount != suspensions else { throw error }
            }
        }
    }

    private static func write(
        _ samples: [Float], to file: AVAudioFile, format: AVAudioFormat
    ) throws -> Int {
        guard !samples.isEmpty,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData?[0]
        else { return 0 }
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            channel.update(from: base, count: source.count)
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        try file.write(from: buffer)
        return samples.count
    }
}
