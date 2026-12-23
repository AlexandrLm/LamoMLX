import Foundation

import MLX
import MLXLLM
import MLXLMCommon

#if os(iOS)
    import UIKit
#endif

/// `--draft-bench -`: answers the same prompts with and without a drafter.
/// Greedy runs also compare the tokens, because a drafter must not change
/// what the model says. Works in Release; configuration comes from stdin, or
/// from `LAMOMLX_DRAFT_CONFIG` on a phone.
nonisolated struct DraftBenchConfig: Decodable, Sendable {
    nonisolated struct Prompt: Decodable, Sendable {
        let set: String
        /// Token ids with the chat template applied.
        let tokens: [Int]
    }

    nonisolated enum Sampling: String, Decodable, Sendable {
        case greedy
        /// The app's settings for the model at temperature 0: checks the
        /// repetition penalty, which the drafter's target applies itself.
        case penalty
        /// The sampler the app uses for the model by default.
        case app
    }

    var variant: String?
    /// Repositories to compare, in this order; all drafters of the family
    /// when omitted.
    var drafts: [String]?
    /// Downloads missing drafters first.
    var download: Bool?
    var maxTokens: Int?
    var sampling: Sampling?
    /// Drafted tokens per pass; the drafter's own default when omitted.
    var draftTokens: Int?
    var adaptive: Bool?
    var temperature: Float?
    var topK: Int?
    /// Runs without a drafter: before, or before and after (default 2).
    var plainRuns: Int?
    /// Compares the logits of the wrapped and the library's LFM3 first.
    var checkLogits: Bool?
    /// Consecutive messages of a real chat session with the app's settings;
    /// used instead of `prompts`.
    var chat: [String]?
    var thinking: Bool?
    var prompts: [Prompt]?
}

nonisolated struct DraftBenchRun: Sendable {
    let tokens: [Int]
    let decodeSeconds: Double
    let firstTokenSeconds: Double
    let statistics: DraftStatistics?
    let fallbackReason: String?
}

extension InferenceEngine {
    /// Decodes one prompt outside the chat session. `drafts` uses the drafter
    /// loaded by the settings.
    func draftBenchRun(
        tokens: [Int], maxTokens: Int, settings: GenerationSettings,
        sampling: DraftBenchConfig.Sampling, drafts: Bool, draftTokens: Int?, adaptive: Bool,
        stopTokenIDs: Set<Int>
    ) async throws -> DraftBenchRun {
        await waitUntilIdle()
        guard let container else { throw InferenceError.notLoaded }
        if drafts, draft == nil { throw DrafterError.notDownloaded }
        isGenerating = true
        defer { finishGeneration() }

        var parameters = GenerateParameters(maxTokens: maxTokens, temperature: 0)
        if sampling != .greedy {
            parameters = makeParameters(settings, variant: loadedVariant, drafts: drafts)
            parameters.maxTokens = maxTokens
        }
        let chosen = parameters
        let draft = drafts ? draft : nil
        return try await (draft?.target ?? container).perform { context in
            let input = LMInput(text: .init(tokens: MLXArray(tokens)))
            let clock = ContinuousClock()
            let start = clock.now
            if let draft {
                let count = draftTokens ?? draft.model.architecture.draftTokens
                var iterator = try MTPSpeculativeTokenIterator(
                    input: input, mainModel: context.model, drafter: draft.box.drafter,
                    parameters: chosen, blockSize: count + 1,
                    blockSizing: adaptive ? .adaptive : .fixed)
                var run = Self.drain(
                    &iterator, clock: clock, start: start, stopTokenIDs: stopTokenIDs)
                run = DraftBenchRun(
                    tokens: run.tokens, decodeSeconds: run.decodeSeconds,
                    firstTokenSeconds: run.firstTokenSeconds,
                    statistics: iterator.speculativeDecodingTelemetry.map {
                        DraftStatistics(
                            passes: $0.targetModelCallCount, tokens: $0.emittedTokenCount,
                            draftedTokens: $0.draftTokenCount,
                            acceptedTokens: $0.acceptedDraftTokenCount)
                    },
                    fallbackReason: iterator.passthroughReason)
                return run
            }
            var iterator = try TokenIterator(
                input: input, model: context.model, parameters: chosen)
            return Self.drain(&iterator, clock: clock, start: start, stopTokenIDs: stopTokenIDs)
        }
    }

    private nonisolated static func drain<Source: TokenIteratorProtocol>(
        _ iterator: inout Source, clock: ContinuousClock, start: ContinuousClock.Instant,
        stopTokenIDs: Set<Int>
    ) -> DraftBenchRun {
        var tokens = [Int]()
        var first: ContinuousClock.Instant?
        while let token = iterator.next() {
            if first == nil { first = clock.now }
            tokens.append(token)
            if stopTokenIDs.contains(token) { break }
        }
        let end = clock.now
        Memory.clearCache()
        return DraftBenchRun(
            tokens: tokens,
            decodeSeconds: PerfProtocol.seconds(end - (first ?? end)),
            firstTokenSeconds: PerfProtocol.seconds((first ?? end) - start),
            statistics: nil, fallbackReason: nil)
    }

    /// How far each token of a greedy answer is from the best one in a single
    /// uncached pass of the library's LFM3. Batched and single-token passes
    /// round differently, so near-ties may go either way with or without a
    /// drafter; anything larger means a wrong cache.
    func draftBenchGaps(prompt: [Int], answer: [Int]) async throws -> [Float] {
        guard let container else { throw InferenceError.notLoaded }
        return await container.perform { context in
            let ids = MLXArray(prompt + answer.dropLast())[.newAxis]
            let logits = context.model(ids, cache: nil)[0, (prompt.count - 1)...]
            let chosen = takeAlong(logits, MLXArray(answer)[0..., .newAxis], axis: -1)
            let gaps = (logits.max(axis: -1, keepDims: true) - chosen).asType(.float32)
                .flattened().asArray(Float.self)
            Memory.clearCache()
            return gaps
        }
    }

    /// Largest logit difference between the library's LFM3 and the wrapper:
    /// in one pass, and after rejected tokens were taken back. The second part
    /// needs a prompt inside the sliding window of 256 tokens.
    func draftBenchLogitDifference(tokens: [Int]) async throws -> (pass: Float, rewind: Float) {
        guard let container, let draft else { throw InferenceError.notLoaded }
        let box = draft.box
        return try await container.perform { context in
            guard let base = context.model as? LFM3Model else { throw InferenceError.notLoaded }
            let target = try LFM3DraftTarget(
                base: base, drafter: box.drafter, repetitionPenalty: nil,
                repetitionContextSize: 0)
            let ids = MLXArray(tokens)[.newAxis]
            let split = tokens.count - 24
            let baseCache = try base.newCache(parameters: nil)
            let cache = try target.newCache(parameters: nil)

            func difference(_ a: MLXArray, _ b: MLXArray) -> Float {
                abs(a.asType(.float32) - b.asType(.float32)).max().item(Float.self)
            }
            let pass = difference(
                base(ids[0..., ..<split], cache: baseCache),
                target(ids[0..., ..<split], cache: cache))

            // Sixteen wrong tokens, taken back except for the first one.
            let wrong = concatenated(
                [ids[0..., split ..< (split + 1)], MLXArray(Array(100 ..< 115))[.newAxis]], axis: 1)
            eval(target(wrong, cache: cache))
            guard canTrimPromptCache(cache), trimPromptCache(cache, numTokens: 15) == 15 else {
                return (pass, .infinity)
            }
            _ = base(ids[0..., split ..< (split + 1)], cache: baseCache)
            let rest = ids[0..., (split + 1)...]
            return (pass, difference(base(rest, cache: baseCache), target(rest, cache: cache)))
        }
    }
}

enum DraftBench {
    static func run(configPath: String?) async {
        let data =
            configPath.flatMap { path -> Data? in
                path == "-"
                    ? FileHandle.standardInput.readDataToEndOfFile()
                    : try? Data(contentsOf: URL(fileURLWithPath: path))
            } ?? ProcessInfo.processInfo.environment["LAMOMLX_DRAFT_CONFIG"].map { Data($0.utf8) }
            ?? Data()
        #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = true
        #endif
        do {
            try await run(try JSONDecoder().decode(DraftBenchConfig.self, from: data))
            exit(0)
        } catch {
            print("DRAFT_BENCH ERROR \(error)")
            exit(1)
        }
    }

    /// A phone slows down when it warms up or saves power.
    private static func conditions() -> String {
        let thermal =
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: "nominal"
            case .fair: "fair"
            case .serious: "serious"
            case .critical: "critical"
            @unknown default: "unknown"
            }
        return "thermal \(thermal)"
            + (ProcessInfo.processInfo.isLowPowerModeEnabled ? ", low power mode" : "")
    }

    /// The path a user takes: history, detokenizer and tool parser included.
    /// Before each chat an answer is stopped halfway and the session rebuilt,
    /// as after the Stop button.
    private static func runChat(
        _ messages: [String], config: DraftBenchConfig, variant: ModelVariant,
        drafts: [DraftModel]
    ) async throws {
        var settings = variant.recommendedSettings()
        settings.thinkingEnabled = config.thinking ?? true
        settings.maxTokens = config.maxTokens ?? settings.maxTokens
        let engine = InferenceEngine()
        try await engine.load(
            model: variant, settings: settings, history: [], toolsEnabled: false,
            progress: { _ in })
        for draft in [nil] + drafts.map(Optional.some) {
            settings.draftModelID = draft?.id
            try await engine.apply(settings: settings, history: [])
            var chunks = 0
            let stopped = Task {
                for try await event in engine.stream(prompt: messages[0]) {
                    if case .info = event { continue }
                    chunks += 1
                    if chunks == 25 { break }
                }
            }
            try await stopped.value
            try await engine.apply(settings: settings, history: [])

            var tokens = 0
            var seconds = 0.0
            var passes = 0
            var drafted = 0
            var firstTokens = [String]()
            var lastAnswer = ""
            for message in messages {
                let start = ContinuousClock.now
                var first: Duration?
                lastAnswer = ""
                for try await event in engine.stream(prompt: message) {
                    switch event {
                    case .info(let info):
                        tokens += info.generatedTokens
                        if info.tokensPerSecond > 0 {
                            seconds += Double(info.generatedTokens) / info.tokensPerSecond
                        }
                        passes += info.draft?.passes ?? 0
                        drafted += info.draft?.tokens ?? 0
                    case .text(let chunk):
                        if first == nil { first = ContinuousClock.now - start }
                        lastAnswer += chunk
                    case .reasoning:
                        if first == nil { first = ContinuousClock.now - start }
                    case .tool:
                        break
                    }
                }
                firstTokens.append(
                    String(format: "%.0f", PerfProtocol.seconds(first ?? .zero) * 1000))
            }
            print(
                "\(draft?.title ?? "plain") | chat "
                    + String(
                        format: "%.0f tok/s, %.2f/pass, %d tokens, first ", Double(tokens) / seconds,
                        passes > 0 ? Double(drafted) / Double(passes) : 1.0, tokens)
                    + firstTokens.joined(separator: "/") + " ms, stopped after \(chunks) chunks")
            print("  " + lastAnswer.replacingOccurrences(of: "\n", with: " ").prefix(160))
        }
        await engine.unload()
    }

    private static func run(_ config: DraftBenchConfig) async throws {
        // Without a window in front the app is napped after half a minute and
        // the GPU slows to less than half; sleep would count as decoding time.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical], reason: "Benchmark")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        guard
            let variant = ModelCatalog.variants.first(where: {
                $0.id == config.variant ?? "LiquidAI/LFM3-1.7B-MLX-8bit"
            }), ModelLibrary.isCached(variant)
        else { throw InferenceError.notLoaded }
        let compatible = DraftModel.compatible(with: variant)
        let drafts = config.drafts?.compactMap { id in compatible.first { $0.id == id } } ?? compatible
        for draft in drafts where config.download == true && !draft.isDownloaded {
            print("downloading \(draft.id)")
            try await draft.download { _ in }
        }
        if let messages = config.chat {
            try await runChat(messages, config: config, variant: variant, drafts: drafts)
            return
        }
        let prompts = config.prompts ?? []
        guard !prompts.isEmpty else { throw InferenceError.notLoaded }

        let maxTokens = config.maxTokens ?? 256
        let sampling = config.sampling ?? .greedy
        var settings = variant.recommendedSettings()
        settings.temperature = sampling == .app ? config.temperature ?? settings.temperature : 0
        settings.topK = config.topK ?? settings.topK
        if sampling == .greedy {
            // The drafter repeats the penalty from the settings, so it has to
            // match the plain argmax the greedy runs verify with.
            settings.repetitionPenalty = 1
        }
        let engine = InferenceEngine()
        try await engine.load(
            model: variant, settings: settings, history: [], toolsEnabled: false,
            progress: { _ in })
        let stopTokenIDs = PerfManifest.snapshotDirectory(for: variant)
            .flatMap { try? Data(contentsOf: $0.appendingPathComponent("generation_config.json")) }
            .map(PerfStopTokens.parseGenerationConfig) ?? []

        var sets = [String]()
        for prompt in prompts where !sets.contains(prompt.set) { sets.append(prompt.set) }
        print(
            "\(variant.id) \(sampling.rawValue) max \(maxTokens) tokens, "
                + "\(prompts.count) prompts, stops \(stopTokenIDs.sorted())")

        var reference = [[Int]]()
        var referenceSpeed = [String: Double]()
        // The plain run is repeated last: a busy GPU or a warm chip shows as
        // a difference between the two.
        let plainRuns = config.plainRuns ?? 2
        let builds: [DraftModel?] =
            (plainRuns > 0 ? [nil] : []) + drafts.map(Optional.some) + (plainRuns > 1 ? [nil] : [])
        for draft in builds {
            settings.draftModelID = draft?.id
            try await engine.apply(settings: settings, history: [])
            if draft != nil, case .unavailable(let reason) = await engine.draftState() {
                print("\(draft!.title): \(reason)")
                continue
            }
            if draft != nil, config.checkLogits == true,
                let long = prompts.max(by: { $0.tokens.count < $1.tokens.count })
            {
                let tokens = Array(
                    Array(repeating: long.tokens, count: 3).flatMap { $0 }.prefix(230))
                let difference = try await engine.draftBenchLogitDifference(tokens: tokens)
                print(
                    "\(draft!.title): logits differ by \(difference.pass) in a pass of "
                        + "\(tokens.count), \(difference.rewind) after a rewind")
            }
            func answer(_ prompt: DraftBenchConfig.Prompt, _ limit: Int) async throws
                -> DraftBenchRun
            {
                try await engine.draftBenchRun(
                    tokens: prompt.tokens, maxTokens: limit, settings: settings,
                    sampling: sampling, drafts: draft != nil, draftTokens: config.draftTokens,
                    adaptive: config.adaptive ?? true, stopTokenIDs: stopTokenIDs)
            }
            _ = try await answer(prompts[0], 48)
            Memory.peakMemory = 0

            var runs = [DraftBenchRun]()
            for prompt in prompts { runs.append(try await answer(prompt, maxTokens)) }
            let peak = Double(Memory.peakMemory) / 1e9

            var columns = [String]()
            for set in sets {
                let indices = prompts.indices.filter { prompts[$0].set == set }
                let decoded = indices.reduce(0) { $0 + runs[$1].tokens.count - 1 }
                let seconds = indices.reduce(0) { $0 + runs[$1].decodeSeconds }
                let speed = Double(decoded) / seconds
                if reference.isEmpty { referenceSpeed[set] = speed }
                let passes = indices.reduce(0) { $0 + (runs[$1].statistics?.passes ?? 0) }
                let emitted = indices.reduce(0) { $0 + (runs[$1].statistics?.tokens ?? 0) }
                let first = indices.reduce(0) { $0 + runs[$1].firstTokenSeconds }
                    / Double(indices.count)
                var column = String(
                    format: "%@ %.0f tok/s x%.2f %.2f/pass first %.0f ms", set, speed,
                    speed / (referenceSpeed[set] ?? speed),
                    passes > 0 ? Double(emitted) / Double(passes) : 1.0, first * 1000)
                if sampling != .app, !reference.isEmpty {
                    let same = indices.filter { runs[$0].tokens == reference[$0] }.count
                    column += " same \(same)/\(indices.count)"
                }
                columns.append(column)
            }
            print(
                "\(draft?.title ?? "plain") | " + columns.joined(separator: " | ")
                    + String(format: " | peak %.2f GB", peak) + " | " + Self.conditions())
            var gaps = [Float]()
            for (index, run) in runs.enumerated() {
                if let reason = run.fallbackReason { print("  \(index): fell back: \(reason)") }
                guard sampling == .greedy else { continue }
                gaps += try await engine.draftBenchGaps(
                    prompt: prompts[index].tokens, answer: run.tokens)
            }
            if !gaps.isEmpty {
                print(
                    String(
                        format: "  %d tokens, %d not the best one, largest logit gap %.3f",
                        gaps.count, gaps.filter { $0 > 0 }.count, gaps.max() ?? 0))
            }
            if reference.isEmpty { reference = runs.map(\.tokens) }
        }
        await engine.unload()
    }
}
