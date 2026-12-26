import Foundation
import FoundationModels

/// Collects one answer of the system model: its text piece by piece and the
/// numbers the app shows about it.
nonisolated struct SystemModelAnswer {
    private(set) var text = SnapshotText()
    private let limit: Int?
    private let startedAt = ContinuousClock.now
    private var firstTextAt: ContinuousClock.Instant?
    private var lastTextAt: ContinuousClock.Instant?
    private var usage: LanguageModelSession.Usage?

    init(options: GenerationOptions) {
        limit = options.maximumResponseTokens
    }

    mutating func observe(
        _ snapshot: String, usage: LanguageModelSession.Usage, relay: SystemToolRelay
    ) -> [InferenceEvent] {
        self.usage = usage
        let events = text.advance(to: snapshot, toolCalls: relay.calls)
        if !events.isEmpty {
            let now = ContinuousClock.now
            firstTextAt = firstTextAt ?? now
            lastTextAt = now
        }
        return events
    }

    /// Nil when the system did not count: the app then estimates by the text.
    func info(relay: SystemToolRelay, isCut: Bool = false) -> InferenceInfo? {
        guard let usage, usage.output.totalTokenCount > 0 else { return nil }
        // With tools the text begins after the calls were written and
        // answered, so only the sum of all steps can be timed.
        let usedTools = relay.calls > 0
        let end = lastTextAt ?? .now
        let reading = usedTools ? .zero : startedAt.duration(to: firstTextAt ?? end)
        let writing =
            usedTools
            ? startedAt.duration(to: end) - relay.waited : (firstTextAt ?? end).duration(to: end)
        return Self.info(
            input: usage.input.totalTokenCount, cached: usage.input.cachedTokenCount,
            output: usage.output.totalTokenCount,
            reading: reading / .seconds(1), writing: writing / .seconds(1),
            // A limit applies to one response, and an answer with tools is
            // several of them.
            isCut: isCut || (!usedTools && limit.map { usage.output.totalTokenCount >= $0 } == true))
    }

    static func info(
        input: Int, cached: Int, output: Int, reading: Double, writing: Double, isCut: Bool
    ) -> InferenceInfo {
        InferenceInfo(
            tokensPerSecond: writing > 0 ? Double(output) / writing : 0,
            generatedTokens: output,
            stopReason: isCut ? .length : .stop,
            promptTokens: max(0, input - cached),
            cachedPromptTokens: cached,
            promptSeconds: max(0, reading),
            generationSeconds: max(0, writing))
    }
}

/// The app's generation settings in the terms of the framework. It has no
/// repetition penalty, takes either top-p or top-k, and its temperature ends
/// at one.
nonisolated enum SystemModelOptions {
    static func chat(_ settings: GenerationSettings) -> GenerationOptions {
        // A limit cuts the answer in the middle of a sentence, so only one the
        // user has lowered is passed on.
        let usual = min(GenerationSettings.defaults.maxTokens, settings.contextTokens)
        return make(
            ModelSamplingPreset(
                temperature: settings.temperature, topP: settings.topP, topK: settings.topK,
                repetitionPenalty: settings.repetitionPenalty),
            maxTokens: settings.maxTokens < usual ? settings.maxTokens : nil)
    }

    static func make(_ sampling: ModelSamplingPreset, maxTokens: Int?) -> GenerationOptions {
        var options = GenerationOptions(maximumResponseTokens: maxTokens.map { max(1, $0) })
        // Untouched values mean that the system chooses.
        guard sampling != .systemChoice else { return options }
        guard sampling.temperature > 0 else {
            options.samplingMode = .greedy
            return options
        }
        options.temperature = min(1, Double(sampling.temperature))
        if sampling.topP < 1 {
            options.samplingMode = .random(probabilityThreshold: Double(sampling.topP))
        } else if sampling.topK > 0 {
            options.samplingMode = .random(top: sampling.topK)
        }
        return options
    }

    /// The most likely answer, for summaries and titles.
    static func exact(maxTokens: Int) -> GenerationOptions {
        GenerationOptions(samplingMode: .greedy, maximumResponseTokens: max(1, maxTokens))
    }
}

nonisolated extension ModelSamplingPreset {
    /// Recommended for the system model: Apple tunes the defaults for every
    /// version and leaves them to the framework.
    static let systemChoice = ModelSamplingPreset(
        temperature: 1, topP: 1, topK: 0, repetitionPenalty: 1)
}
