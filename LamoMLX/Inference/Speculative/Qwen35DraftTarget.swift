import MLX
import MLXLMCommon
import MLXNN
import MLXVLM

/// Qwen3.5 for a session with its multi-token prediction head.
///
/// The library drafts for `Qwen35` itself; this wrapper only adds
/// `PromptCheckpoint`. The head keeps a cache of its own that is filled from
/// the hidden states of the whole prompt, so those are part of the checkpoint:
/// filling one layer again is cheap, reading the chat with all 32 is not.
nonisolated final class Qwen35DraftTarget: Module, LanguageModel {
    let base: Qwen35
    let checkpoint: PromptCheckpoint

    init(base: any LanguageModel, checkpoint: PromptCheckpoint) throws {
        guard let base = base as? Qwen35 else {
            throw DrafterError.incompatibleTarget("Qwen3.5")
        }
        self.base = base
        self.checkpoint = checkpoint
        super.init()
    }

    func prepare(
        _ input: LMInput, cache: [KVCache], state: LMOutput.State?, prefill: PrefillParameters
    ) throws -> PrepareResult {
        checkpoint.reset()
        // Answers without a drafter, and so all answers about images, go
        // through the session's own checkpoints.
        guard state?[mtpEmitFlagKey] == true, input.image == nil, input.video == nil,
            cache.allSatisfy({ $0.offset == 0 })
        else {
            return try base.prepare(input, cache: cache, state: state, prefill: prefill)
        }
        let tokens = input.text.tokens.reshaped(-1).asType(.int32)
        let ids = tokens.asArray(Int32.self)

        var state = state
        var hidden = [MLXArray]()
        var start = 0
        /// Reads the prompt up to `end`.
        func read(to end: Int) throws -> LMOutput? {
            state?[mtpEmitFlagKey] = true
            state?[mtpLastHiddenStatesKey] = nil
            let part = LMInput(tokens: tokens[start ..< end][.newAxis])
            guard
                case .logits(let output) = try base.prepare(
                    part, cache: cache, state: state, prefill: prefill),
                let rows = output.state?[mtpLastHiddenStatesKey], rows.dim(1) == end - start
            else { return nil }
            hidden.append(rows)
            state = output.state
            start = end
            return output
        }

        if let restored = checkpoint.restore(for: ids, into: cache),
            let rows = restored.hidden
        {
            state = restored.state
            hidden = [rows]
            start = restored.tokens.count
        }
        if let position = checkpoint.position(in: ids, after: start) {
            guard try read(to: position) != nil else {
                throw DrafterError.incompatibleTarget("hidden states")
            }
            let rows = concatenated(hidden, axis: 1)
            hidden = [rows]
            checkpoint.save(ids[..<position], cache: cache, hidden: rows, state: state)
        }
        guard let output = try read(to: ids.count) else {
            throw DrafterError.incompatibleTarget("hidden states")
        }
        state?[mtpLastHiddenStatesKey] = concatenated(hidden, axis: 1)
        return .logits(LMOutput(logits: output.logits, state: state))
    }

    // MARK: - Unchanged

    func callAsFunction(
        _ input: LMInput.Text, cache: [KVCache]?, state: LMOutput.State?
    ) -> LMOutput {
        base(input, cache: cache, state: state)
    }

    func nextTokenLogits(
        _ input: LMInput.Text, cache: [KVCache]?, state: LMOutput.State?
    ) -> LMOutput {
        base.nextTokenLogits(input, cache: cache, state: state)
    }

    func newCache(parameters: GenerateParameters?) throws -> [KVCache] {
        try base.newCache(parameters: parameters)
    }

    var capabilities: LMModelCapabilities { base.capabilities }
    var toolCallFormat: ToolCallFormat? { base.toolCallFormat }
    var reasoningConfig: ReasoningConfig? { base.reasoningConfig }

    func validate(tokenizer: any Tokenizer) throws { try base.validate(tokenizer: tokenizer) }
}

extension Qwen35DraftTarget: ModelComponentsProviding {
    var modelComponents: [ModelComponent: [CheckpointComponent]] { base.modelComponents }
    var onDemandComponents: [AnyOnDemandComponent] { base.onDemandComponents }
}

extension Qwen35DraftTarget: SpeculativeCacheRewindModel {
    var maximumNativeTargetCacheRewind: Int { base.maximumNativeTargetCacheRewind }
}

/// `prepare` returns the hidden states of the whole prompt, however many
/// chunks it was read in. The library does not know that about `Qwen35` and
/// would read a long prompt in one pass, which takes gigabytes more.
extension Qwen35DraftTarget: MTPChunkedPromptPrefillModel {}

extension Qwen35DraftTarget: PreparedInputSplitting {
    func splitPreparedInput(_ input: LMInput, droppingFirst prefixTokenCount: Int) -> LMInput? {
        base.splitPreparedInput(input, droppingFirst: prefixTokenCount)
    }
}

/// The library's prediction head, which accepts nothing but `Qwen35`, working
/// with the wrapper around it.
nonisolated final class Qwen35Drafter: Module, ResumableMTPDrafterModel {
    private let head: any ResumableMTPDrafterModel

    init(_ head: any MTPDrafterModel) throws {
        guard let head = head as? any ResumableMTPDrafterModel else {
            throw DrafterError.unsupported(String(describing: type(of: head)))
        }
        self.head = head
        super.init()
    }

    private func model(_ target: any LanguageModel) -> any LanguageModel {
        (target as? Qwen35DraftTarget)?.base ?? target
    }

    var maximumBlockSize: Int? { head.maximumBlockSize }
    var requiresSharedTargetKV: Bool { head.requiresSharedTargetKV }
    var requiresPromptPrefill: Bool { head.requiresPromptPrefill }
    var requiresGreedySampling: Bool { head.requiresGreedySampling }
    var targetLayerIds: [Int]? { head.targetLayerIds }

    func validateCompatibility(with target: any LanguageModel) throws {
        try head.validateCompatibility(with: model(target))
    }

    func makeState(parameters: GenerateParameters?) -> MTPDrafterState {
        head.makeState(parameters: parameters)
    }

    func prepareDrafterState(
        target: any LanguageModel, promptTokens: MLXArray, targetHidden: MLXArray,
        firstBonus: MLXArray, positionDeltas: MLXArray?, state: inout MTPDrafterState,
        sampler: any LogitSampler
    ) {
        head.prepareDrafterState(
            target: model(target), promptTokens: promptTokens, targetHidden: targetHidden,
            firstBonus: firstBonus, positionDeltas: positionDeltas, state: &state,
            sampler: sampler)
    }

    func draftBlock(
        target: any LanguageModel, lastToken: MLXArray, lastHidden: MLXArray,
        sharedKV: [String: (MLXArray, MLXArray)], positionDeltas: MLXArray?, queryOffset: Int,
        blockSize: Int, sampler: any LogitSampler
    ) -> MLXArray {
        head.draftBlock(
            target: model(target), lastToken: lastToken, lastHidden: lastHidden,
            sharedKV: sharedKV, positionDeltas: positionDeltas, queryOffset: queryOffset,
            blockSize: blockSize, sampler: sampler)
    }

    func draftBlock(
        target: any LanguageModel, lastToken: MLXArray, lastHidden: MLXArray,
        sharedKV: [String: (MLXArray, MLXArray)], positionDeltas: MLXArray?, queryOffset: Int,
        blockSize: Int, state: inout MTPDrafterState, sampler: any LogitSampler
    ) -> MLXArray {
        head.draftBlock(
            target: model(target), lastToken: lastToken, lastHidden: lastHidden,
            sharedKV: sharedKV, positionDeltas: positionDeltas, queryOffset: queryOffset,
            blockSize: blockSize, state: &state, sampler: sampler)
    }

    func commitDrafterState(
        target: any LanguageModel, targetHidden: MLXArray, draftTokens: MLXArray,
        acceptedCount: Int, finalToken: MLXArray, positionDeltas: MLXArray?,
        state: inout MTPDrafterState, sampler: any LogitSampler
    ) {
        head.commitDrafterState(
            target: model(target), targetHidden: targetHidden, draftTokens: draftTokens,
            acceptedCount: acceptedCount, finalToken: finalToken,
            positionDeltas: positionDeltas, state: &state, sampler: sampler)
    }

    func finalizeDrafterState(
        target: any LanguageModel, targetBoundaryHidden: MLXArray,
        targetProcessedTokenCount: Int, discardedTargetTokens: Int, positionDeltas: MLXArray?,
        state: inout MTPDrafterState
    ) -> Bool {
        head.finalizeDrafterState(
            target: model(target), targetBoundaryHidden: targetBoundaryHidden,
            targetProcessedTokenCount: targetProcessedTokenCount,
            discardedTargetTokens: discardedTargetTokens, positionDeltas: positionDeltas,
            state: &state)
    }

    func resumeDrafterState(
        target: any LanguageModel, suffixTokens: MLXArray, suffixTargetHidden: MLXArray,
        targetBoundaryHidden: MLXArray, firstBonus: MLXArray, positionDeltas: MLXArray?,
        state: inout MTPDrafterState, sampler: any LogitSampler
    ) -> Bool {
        head.resumeDrafterState(
            target: model(target), suffixTokens: suffixTokens,
            suffixTargetHidden: suffixTargetHidden, targetBoundaryHidden: targetBoundaryHidden,
            firstBonus: firstBonus, positionDeltas: positionDeltas, state: &state,
            sampler: sampler)
    }
}
