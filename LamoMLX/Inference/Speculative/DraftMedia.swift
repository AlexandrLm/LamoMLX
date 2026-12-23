import MLX
import MLXLMCommon
import MLXNN

/// Images of the prompt a session with a drafter is about to run.
///
/// `ChatSession` does not draft when the prepared prompt has images: an
/// ordinary draft model would have to read them again. The LFM3 drafters get
/// everything from the layers of the chat model, so for them the limit has no
/// reason. The processor of such a session therefore hands the images over
/// here, and the session sees a prompt of tokens.
///
/// One instance belongs to one session, which prepares and runs its prompts
/// strictly in turn.
nonisolated final class DraftMedia: @unchecked Sendable {
    private var prompt: LMInput?

    /// Remembers the images of `input` and returns its tokens. Video stays
    /// where it is and is answered without a drafter.
    fileprivate func hold(_ input: LMInput) -> LMInput {
        guard input.image != nil, input.video == nil, input.audio == nil else {
            prompt = nil
            return input
        }
        prompt = input
        return LMInput(tokens: input.text.tokens)
    }

    /// What `model` needs to embed `tokens`, or nil when they have no images.
    ///
    /// `tokens` are the end of the held prompt: the session leaves out what
    /// is already in its cache, and the images there are not read again.
    func take(for input: LMInput, tokens: MLXArray, model: any LanguageModel) throws -> LMInput? {
        defer { prompt = nil }
        if input.image != nil || input.video != nil { return input }
        guard let prompt else { return nil }
        let all = prompt.text.tokens.reshaped(-1)
        let cached = all.size - tokens.size
        guard cached >= 0, arrayEqual(all[cached...], tokens).item(Bool.self) else {
            throw DrafterError.incompatibleTarget("images")
        }
        guard cached > 0 else { return prompt }
        guard
            let rest = (model as? any PreparedInputSplitting)?
                .splitPreparedInput(prompt, droppingFirst: cached)
        else { throw DrafterError.incompatibleTarget("images") }
        return rest.image == nil ? nil : rest
    }
}

/// The model's own processor, with the images set aside for `LFM3DraftTarget`.
nonisolated struct DraftMediaProcessor: UserInputProcessor {
    let base: any UserInputProcessor
    let media: DraftMedia

    func prepare(input: UserInput) async throws -> LMInput {
        media.hold(try await base.prepare(input: input))
    }
}

/// The first norm of LFM3-VL's language model, which can also hand out its
/// input: the embeddings of the prompt with the images in place.
nonisolated final class EmbeddingProbe: RMSNorm {
    private var isRecording = false
    private var recorded: MLXArray?

    /// Puts a probe with the same weights in place of the layer's norm, or
    /// returns the one that is already there.
    static func install(in layer: Module) throws -> EmbeddingProbe {
        let key = "operator_norm"
        guard case .value(let module)? = layer.children()[key], let norm = module as? RMSNorm
        else { throw DrafterError.incompatibleTarget(key) }
        if let probe = norm as? EmbeddingProbe { return probe }
        let probe = EmbeddingProbe(dimensions: norm.weight.dim(0), eps: norm.eps)
        probe.update(parameters: norm.parameters())
        try layer.update(modules: ModuleChildren(values: [key: .value(probe)]), verify: .none)
        return probe
    }

    /// Input of this norm during `pass`.
    func record(_ pass: () throws -> Void) throws -> MLXArray {
        isRecording = true
        defer {
            isRecording = false
            recorded = nil
        }
        try pass()
        guard let recorded else { throw DrafterError.incompatibleTarget("embeddings") }
        return recorded
    }

    override func callAsFunction(_ x: MLXArray) -> MLXArray {
        if isRecording, recorded == nil { recorded = x }
        return super.callAsFunction(x)
    }
}
