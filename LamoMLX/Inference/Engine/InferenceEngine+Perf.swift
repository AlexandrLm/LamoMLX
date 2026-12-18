import Foundation

import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM

/// Raw timings and MLX memory for one prefill + decode measurement. Plain
/// Sendable data: the runner never sees MLX types.
///
/// The prompt pass ends at the first generated token (`TokenIterator` cannot
/// separate prefill from the first sampling step), so `prefillSeconds` equals
/// `ttftSeconds` and `energyPrefillJ` covers the same window. Decode starts
/// after the first token and holds exactly `decodeTokens` tokens.
nonisolated struct PerfRawSample: Sendable {
    let prefillTokens: Int
    let decodeTokens: Int
    let prefillSeconds: Double
    let ttftSeconds: Double
    let decodeSeconds: Double
    let mlxActiveBytes: Int
    let mlxCacheBytes: Int
    let mlxPeakBytes: Int
    let energyPrefillJ: Double?
    let energyDecodeJ: Double?
}

/// One sample of the continuous decode test.
nonisolated struct PerfLongRunRaw: Sendable {
    let elapsedSeconds: Double
    let tokens: Int
    let tokensPerSecond: Double
    let energyJ: Double?
    let joulesPerToken: Double?
    let thermalState: String
}

/// Output of one parity-check prompt: text, token IDs and prompt length.
nonisolated struct PerfParityOutput: Sendable {
    let output: String
    let tokenIds: [Int]
    let promptTokens: Int
    let seconds: Double
}

extension TokenIterator: PerfTokenSource {}

extension InferenceEngine {
    // MARK: - Tokenizer

    /// Tokenize neutral text without special tokens. Used to build a prompt
    /// of an exact token length for the performance protocol.
    func perfTokenize(_ text: String) async throws -> [Int] {
        guard let container else { throw InferenceError.notLoaded }
        let tokenizer = await container.tokenizer
        return tokenizer.encode(text: text, addSpecialTokens: false)
    }

    // MARK: - Fixed prefill + decode

    /// Runs one raw prefill of `prefillTokens` and exactly `decodeTokens`
    /// decode steps after the first token through `TokenIterator`, without EOS
    /// stopping and without `PromptComposition`. MLX memory peak is reset
    /// before the measurement.
    func perfMeasure(
        prefillTokens: [Int],
        decodeTokens: Int,
        kvBits: Int?,
        kvGroupSize: Int,
        quantizedKVStart: Int
    ) async throws -> PerfRawSample {
        await waitUntilIdle()
        guard container != nil else { throw InferenceError.notLoaded }
        guard !prefillTokens.isEmpty, decodeTokens > 0 else {
            throw InferenceError.notLoaded
        }
        isGenerating = true
        defer { finishGeneration() }

        // One extra token: the first one comes from the prompt pass and is
        // not part of the decode window.
        let parameters = GenerateParameters(
            maxTokens: decodeTokens + 1,
            maxKVSize: nil,
            kvBits: kvBits,
            kvGroupSize: kvGroupSize,
            quantizedKVStart: quantizedKVStart,
            temperature: 0,
            topP: 1,
            topK: 1,
            repetitionPenalty: 1,
            repetitionContextSize: 20
        )
        let tokens = prefillTokens
        let limit = decodeTokens
        guard let container else { throw InferenceError.notLoaded }
        return try await container.perform { context in
            Memory.peakMemory = 0
            let clock = ContinuousClock()
            let energyStart = PerfProbes.energyNanojoules()
            let start = clock.now
            let input = LMInput(text: .init(tokens: MLXArray(tokens)))
            // `init` only schedules the prompt (asyncEval); the first `next()`
            // inside `splitAtFirstToken` waits for it.
            var iterator = try TokenIterator(
                input: input, model: context.model, parameters: parameters)
            guard
                let marks = PerfProtocol.splitAtFirstToken(
                    source: &iterator, decodeTokens: limit,
                    mark: { (clock.now, PerfProbes.energyNanojoules()) })
            else { throw InferenceError.notLoaded }
            let snapshot = Memory.snapshot()
            let ttft = PerfProtocol.seconds(marks.firstToken.0 - start)
            return PerfRawSample(
                prefillTokens: tokens.count,
                decodeTokens: marks.decodedTokens,
                prefillSeconds: ttft,
                ttftSeconds: ttft,
                decodeSeconds: PerfProtocol.seconds(marks.end.0 - marks.firstToken.0),
                mlxActiveBytes: snapshot.activeMemory,
                mlxCacheBytes: snapshot.cacheMemory,
                mlxPeakBytes: snapshot.peakMemory,
                energyPrefillJ: PerfProbes.joulesDelta(
                    start: energyStart, end: marks.firstToken.1),
                energyDecodeJ: PerfProbes.joulesDelta(
                    start: marks.firstToken.1, end: marks.end.1)
            )
        }
    }

    // MARK: - Long continuous decode

    /// Decodes continuously for `durationSeconds`, restarting the iterator
    /// when its token budget is reached, and reports a sample every
    /// `sampleSeconds`. Energy is measured only around decode windows; when
    /// the iterator restarts, the prompt-pass token and its energy are
    /// excluded from the decode accounting.
    func perfLongRun(
        durationSeconds: Int,
        sampleSeconds: Int,
        prefillTokens: [Int],
        decodeTokens: Int,
        kvBits: Int?,
        kvGroupSize: Int,
        quantizedKVStart: Int,
        onSample: @escaping @Sendable (PerfLongRunRaw) async -> Void
    ) async throws {
        await waitUntilIdle()
        guard container != nil else { throw InferenceError.notLoaded }
        guard !prefillTokens.isEmpty, decodeTokens > 0 else {
            throw InferenceError.notLoaded
        }
        isGenerating = true
        defer { finishGeneration() }

        // One extra token: the first one comes from the prompt pass and is
        // excluded from the decode window after every iterator restart.
        let parameters = GenerateParameters(
            maxTokens: decodeTokens + 1,
            maxKVSize: nil,
            kvBits: kvBits,
            kvGroupSize: kvGroupSize,
            quantizedKVStart: quantizedKVStart,
            temperature: 0,
            topP: 1,
            topK: 1,
            repetitionPenalty: 1,
            repetitionContextSize: 20
        )
        let tokens = prefillTokens
        let duration = durationSeconds
        let interval = sampleSeconds
        guard let container else { throw InferenceError.notLoaded }
        try await container.perform { context in
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(duration)
            var lastSampleAt = clock.now
            var lastEnergy = PerfProbes.energyNanojoules()
            var tokensSinceSample = 0

            func emitSample(at now: ContinuousClock.Instant) async {
                let energyNow = PerfProbes.energyNanojoules()
                let elapsed = PerfProtocol.seconds(now - lastSampleAt)
                let joules = PerfProbes.joulesDelta(
                    start: lastEnergy, end: energyNow)
                let raw = PerfLongRunRaw(
                    elapsedSeconds: elapsed,
                    tokens: tokensSinceSample,
                    tokensPerSecond: elapsed > 0
                        ? Double(tokensSinceSample) / elapsed : 0,
                    energyJ: joules,
                    joulesPerToken: joules.map {
                        $0 / Double(max(1, tokensSinceSample))
                    },
                    thermalState: PerfProbes.thermalState()
                )
                await onSample(raw)
                lastSampleAt = now
                lastEnergy = energyNow
                tokensSinceSample = 0
            }

            while clock.now < deadline {
                if tokensSinceSample > 0 {
                    await emitSample(at: clock.now)
                }
                let input = LMInput(text: .init(tokens: MLXArray(tokens)))
                var iterator = try TokenIterator(
                    input: input, model: context.model, parameters: parameters)
                // The first token waits for the prompt pass. Restarting the
                // iterator re-runs the prompt, so exclude that window from
                // both time and energy accounting.
                guard iterator.next() != nil else { break }
                lastSampleAt = clock.now
                lastEnergy = PerfProbes.energyNanojoules()
                tokensSinceSample = 0
                while clock.now < deadline, iterator.next() != nil {
                    tokensSinceSample += 1
                    let now = clock.now
                    if now - lastSampleAt >= .seconds(interval) {
                        await emitSample(at: now)
                    }
                }
            }
            if tokensSinceSample > 0 {
                await emitSample(at: clock.now)
            }
        }
    }

    // MARK: - Parity check

    /// Greedy generation with the official chat template, no system message
    /// and no tools. Returns token IDs so Python and Swift can compare the
    /// first 32 tokens, not only the text.
    func perfParityGenerate(
        prompt: String,
        maxTokens: Int,
        enableThinking: Bool,
        stopTokenIds: Set<Int> = []
    ) async throws -> PerfParityOutput {
        await waitUntilIdle()
        guard container != nil else { throw InferenceError.notLoaded }
        isGenerating = true
        defer { finishGeneration() }

        let parameters = GenerateParameters(
            maxTokens: maxTokens,
            maxKVSize: nil,
            temperature: 0,
            topP: 1,
            topK: 1,
            repetitionPenalty: 1,
            repetitionContextSize: 20
        )
        let text = prompt
        let thinking = enableThinking
        guard let container else { throw InferenceError.notLoaded }
        return try await container.perform { context in
            let tokenizer = context.tokenizer
            let messages: [[String: any Sendable]] = [
                ["role": "user", "content": text]
            ]
            let promptTokens = try tokenizer.applyChatTemplate(
                messages: messages,
                tools: nil,
                additionalContext: ["enable_thinking": thinking]
            )
            let input = LMInput(text: .init(tokens: MLXArray(promptTokens)))
            let clock = ContinuousClock()
            let start = clock.now
            var iterator = try TokenIterator(
                input: input, model: context.model, parameters: parameters)
            var stops = stopTokenIds
            if let eos = tokenizer.eosTokenId { stops.insert(eos) }
            if let imEnd = tokenizer.convertTokenToId(PerfStopTokens.imEndToken) {
                stops.insert(imEnd)
            }
            var generated: [Int] = []
            for _ in 0..<maxTokens {
                guard let token = iterator.next() else { break }
                if stops.contains(token) { break }
                generated.append(token)
            }
            let output = tokenizer.decode(
                tokenIds: generated, skipSpecialTokens: true)
            // Each prompt uses a fresh KV cache; return its buffers before the
            // next prompt so a 50-prompt parity run does not grow the pool.
            Memory.clearCache()
            return PerfParityOutput(
                output: output,
                tokenIds: generated,
                promptTokens: promptTokens.count,
                seconds: PerfProtocol.seconds(clock.now - start)
            )
        }
    }
}
