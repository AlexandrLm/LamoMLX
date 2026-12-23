import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN

/// LFM3-1.7B, or the language model of LFM3-VL-2B, prepared for a drafter: the
/// same loaded weights, run by a forward pass that can feed the drafter and
/// take rejected tokens back.
///
/// The models in `mlx-swift-lm` hide the outputs of their layers and keep
/// convolution states that cannot be rewound, so speculative decoding cannot
/// start on them. This wrapper borrows their modules, and a chat without a
/// drafter still runs the library's model unchanged.
///
/// The cache holds one entry per LFM3 layer plus one per drafter layer. The
/// drafter entries grow in the same forward pass, so the whole cache is
/// always at one position.
///
/// It also applies the repetition penalty itself, to every row of a pass at
/// once: a row's recent tokens are the inputs up to it. With the library's
/// processor the verifier has to wait for the GPU after each token, which
/// costs a third of the gain. One instance therefore serves one session, and
/// the session's own penalty must be off.
nonisolated final class LFM3DraftTarget: Module, LLMModel {
    /// Modules of one LFM3 layer, borrowed from the loaded model.
    private struct Layer {
        enum Operator {
            case convolution(Convolution)
            case attention(Attention, isSliding: Bool)
        }

        struct Convolution {
            let conv: Conv1d
            let input: Linear
            let output: Linear
            let stateLength: Int
        }

        struct Attention {
            let q: Linear
            let k: Linear
            let v: Linear
            let output: Linear
            let gate: Linear
            let qNorm: RMSNorm
            let kNorm: RMSNorm
            let rope: any RoPELayer
            let heads: Int
            let kvHeads: Int
            let scale: Float
        }

        let `operator`: Operator
        let operatorNorm: RMSNorm
        let postOperatorNorm: RMSNorm?
        let ffnNorm: RMSNorm
        let postFFNNorm: RMSNorm?
        let w1: Linear
        let w2: Linear
        let w3: Linear
    }

    /// Kept out of the module tree: these are the parameters of `base`.
    private struct Parts {
        let layers: [Layer]
        let embedding: Embedding
        let norm: RMSNorm
        let head: Linear?
        /// Reads the embeddings of a prompt with images; nil without vision.
        let probe: EmbeddingProbe?
        let firstFull: Int
        let firstSliding: Int?
        let slidingWindow: Int?
    }

    let base: any LanguageModel
    /// Images of the prompt being prepared; see `DraftMediaProcessor`.
    let media = DraftMedia()
    let checkpoint: PromptCheckpoint
    private let parts: Parts
    private let contextSource: ContextSource

    /// Hides the drafter from this module's parameters.
    private final class ContextSource {
        let drafter: LFM3Drafter
        let taps: Set<Int>
        init(_ drafter: LFM3Drafter) {
            self.drafter = drafter
            self.taps = Set(drafter.configuration.block.targetLayerIDs)
        }
    }

    var drafter: LFM3Drafter { contextSource.drafter }

    /// Nil when repetition is not penalized.
    private let penalty: Float?
    private let penaltyContextSize: Int
    /// Latest input tokens and the position after them.
    private var recentTokens: MLXArray?
    private var recentEnd = 0

    /// Widest verification round: DFlash2's block of 16.
    private static let maximumRound = 32

    init(
        base: any LanguageModel, drafter: LFM3Drafter, repetitionPenalty: Float?,
        repetitionContextSize: Int, checkpoint: PromptCheckpoint = PromptCheckpoint(turnStart: nil)
    ) throws {
        self.base = base
        self.checkpoint = checkpoint
        self.penalty = repetitionPenalty.flatMap {
            $0 == 1 || $0 <= 0 || repetitionContextSize <= 0 ? nil : $0
        }
        self.penaltyContextSize = repetitionContextSize
        self.contextSource = ContextSource(drafter)
        self.parts = try Self.parts(of: base)
        super.init()

        guard drafter.configuration.vocabularySize == parts.embedding.weight.dim(0),
            drafter.configuration.hiddenSize == parts.norm.weight.dim(0),
            let last = drafter.configuration.block.targetLayerIDs.last, last < parts.layers.count
        else {
            throw DrafterError.incompatibleTarget("LFM3")
        }
    }

    private static func parts(of model: any LanguageModel) throws -> Parts {
        let modules = Dictionary(
            model.namedModules(), uniquingKeysWith: { first, _ in first })
        func module<T>(_ path: String, as type: T.Type = T.self) throws -> T {
            guard let found = modules[path] as? T else {
                throw DrafterError.incompatibleTarget(path)
            }
            return found
        }
        // LFM3-VL keeps the same language model one level deeper.
        let hasVision = modules["language_model.model.embed_tokens"] != nil
        let root = hasVision ? "language_model." : ""
        guard let kvHeads = (model as? any KVCacheDimensionProvider)?.kvHeads else {
            throw DrafterError.incompatibleTarget("KV heads")
        }
        // The layer kinds come from the caches the model asks for.
        let caches = try model.newCache(parameters: nil)
        let layers = try caches.enumerated().map { index, cache in
            let prefix = "\(root)model.layers.\(index)"
            let kind: Layer.Operator
            if cache is MambaCache {
                let conv: Conv1d = try module("\(prefix).conv.conv")
                kind = .convolution(
                    .init(
                        conv: conv, input: try module("\(prefix).conv.in_proj"),
                        output: try module("\(prefix).conv.out_proj"),
                        stateLength: conv.weight.dim(1) - 1))
            } else {
                let path = "\(prefix).self_attn"
                let qNorm: RMSNorm = try module("\(path).q_norm")
                let headDim = qNorm.weight.dim(0)
                let gate: Linear = try module("\(path).gate_proj")
                guard let rope = modules["\(path).rope"] as? any RoPELayer else {
                    throw DrafterError.incompatibleTarget("\(path).rope")
                }
                kind = .attention(
                    .init(
                        q: try module("\(path).q_proj"), k: try module("\(path).k_proj"),
                        v: try module("\(path).v_proj"), output: try module("\(path).o_proj"),
                        gate: gate, qNorm: qNorm, kNorm: try module("\(path).k_norm"),
                        rope: rope, heads: gate.shape.0, kvHeads: kvHeads[index],
                        scale: pow(Float(headDim), -0.5)),
                    isSliding: cache.maxSize != nil)
            }
            return Layer(
                operator: kind,
                operatorNorm: try module("\(prefix).operator_norm"),
                postOperatorNorm: modules["\(prefix).post_operator_norm"] as? RMSNorm,
                ffnNorm: try module("\(prefix).ffn_norm"),
                postFFNNorm: modules["\(prefix).post_ffn_norm"] as? RMSNorm,
                w1: try module("\(prefix).feed_forward.w1"),
                w2: try module("\(prefix).feed_forward.w2"),
                w3: try module("\(prefix).feed_forward.w3"))
        }
        func first(sliding: Bool) -> Int? {
            layers.firstIndex {
                if case .attention(_, sliding) = $0.operator { return true }
                return false
            }
        }
        guard let firstFull = first(sliding: false) else {
            throw DrafterError.incompatibleTarget("full attention")
        }
        let firstSliding = first(sliding: true)
        return Parts(
            layers: layers,
            embedding: try module("\(root)model.embed_tokens"),
            norm: try module("\(root)model.embedding_norm"),
            head: modules["\(root)lm_head"] as? Linear,
            probe: hasVision
                ? try EmbeddingProbe.install(in: module("\(root)model.layers.0")) : nil,
            firstFull: firstFull,
            firstSliding: firstSliding,
            slidingWindow: firstSliding.flatMap { caches[$0].maxSize })
    }

    // MARK: - Forward

    func embed(_ tokens: MLXArray) -> MLXArray { parts.embedding(tokens) }

    func unembed(_ hidden: MLXArray) -> MLXArray {
        parts.head?(hidden) ?? parts.embedding.asLinear(hidden)
    }

    /// Final hidden states, and the keys and values of the drafter's context
    /// when the caches of `newCache(parameters:)` are given. `embeddings`
    /// replace those of `tokens` where a prompt has images.
    private func run(
        _ tokens: MLXArray, embeddings: MLXArray? = nil, cache: [KVCache]?
    ) -> (hidden: MLXArray, context: [(MLXArray, MLXArray)]) {
        let length = tokens.dim(1)
        remember(tokens, cache: cache)

        var hidden = embeddings ?? parts.embedding(tokens)
        let fullMask = makeAttentionMask(n: length, cache: cache?[parts.firstFull])
        let slidingMask = parts.firstSliding.map {
            makeAttentionMask(n: length, cache: cache?[$0], windowSize: parts.slidingWindow)
        }
        var taps = [MLXArray]()
        for (index, layer) in parts.layers.enumerated() {
            let input = layer.operatorNorm(hidden)
            var output: MLXArray
            switch layer.operator {
            case .convolution(let convolution):
                output = Self.convolve(input, with: convolution, cache: cache?[index])
            case .attention(let attention, let isSliding):
                output = Self.attend(
                    input, with: attention, mask: isSliding ? slidingMask! : fullMask,
                    cache: cache?[index])
            }
            hidden = hidden + (layer.postOperatorNorm?(output) ?? output)
            let feed = layer.ffnNorm(hidden)
            output = layer.w2(silu(layer.w1(feed)) * layer.w3(feed))
            hidden = hidden + (layer.postFFNNorm?(output) ?? output)
            if contextSource.taps.contains(index) { taps.append(hidden) }
        }

        var context = [(MLXArray, MLXArray)]()
        if let cache {
            context = drafter.extendContext(taps, caches: cache[parts.layers.count...])
            // Plain decoding steps never read the context, so without this
            // their updates would pile up in one unevaluated graph.
            if length == 1 {
                asyncEval(context.flatMap { [$0.0, $0.1] } + [recentTokens].compactMap { $0 })
            }
        }
        return (parts.norm(hidden), context)
    }

    private static func convolve(
        _ x: MLXArray, with layer: Layer.Convolution, cache: KVCache?
    ) -> MLXArray {
        let projected = layer.input(x).split(parts: 3, axis: -1)
        let input = projected[0] * projected[2]
        let states = (cache as? CacheList)?[0] as? ConvolutionStatesCache
        let state =
            states?[0]
            ?? MLXArray.zeros([x.dim(0), layer.stateLength, x.dim(-1)], dtype: input.dtype)
        let window = concatenated([state, input], axis: 1)
        if let states {
            let count = x.dim(1)
            states.commit(
                states: [contiguous(window[0..., count..., 0...])],
                windows: states.keepsWindows(count: count) ? [window] : nil,
                count: count)
        }
        return layer.output(projected[1] * layer.conv(window))
    }

    private static func attend(
        _ x: MLXArray, with layer: Layer.Attention,
        mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?
    ) -> MLXArray {
        let (batch, length) = (x.dim(0), x.dim(1))
        let offset = cache?.ropeOffset
        let queries = layer.qNorm(layer.q(x).reshaped(batch, length, layer.heads, -1))
            .transposed(0, 2, 1, 3)
        let keys = layer.kNorm(layer.k(x).reshaped(batch, length, layer.kvHeads, -1))
            .transposed(0, 2, 1, 3)
        let values = layer.v(x).reshaped(batch, length, layer.kvHeads, -1).transposed(0, 2, 1, 3)
        let output = attentionWithCacheUpdate(
            queries: applyRotaryPosition(layer.rope, to: queries, offset: offset),
            keys: applyRotaryPosition(layer.rope, to: keys, offset: offset),
            values: values, cache: cache, scale: layer.scale, mask: mask
        ).transposed(0, 2, 1, 3)
        let gate = sigmoid(layer.gate(x)).expandedDimensions(axis: -1)
        return layer.output((output * gate).reshaped(batch, length, -1))
    }

    // MARK: - LanguageModel

    func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
        unembed(run(inputs, cache: cache).hidden)
    }

    func callAsFunction(
        _ input: LMInput.Text, cache: [KVCache]?, state: LMOutput.State?
    ) -> LMOutput {
        let (hidden, context) = run(input.tokens, cache: cache)
        guard state?[mtpEmitFlagKey] == true, !context.isEmpty else {
            return LMOutput(logits: sampledLogits(hidden, rows: 1))
        }
        // The pass that ends a prompt samples one token. Verification passes
        // carry the previous drafter state and need every row.
        let rows = state?[mtpLastHiddenStatesKey] == nil ? 1 : hidden.dim(1)
        var next = LMOutput.State()
        next[mtpEmitFlagKey] = true
        next[mtpTargetLayerIdsKey] = state?[mtpTargetLayerIdsKey]
        next[mtpLastHiddenStatesKey] = hidden[0..., (hidden.dim(1) - rows)..., 0...]
        var shared = [String: (MLXArray, MLXArray)]()
        var sources = [String: Int]()
        for (layer, entry) in context.enumerated() {
            shared[LFM3Drafter.contextKey(layer)] = entry
            sources[LFM3Drafter.contextKey(layer)] = parts.layers.count + layer
        }
        next[mtpSharedKVStatesKey] = shared
        next[mtpSharedKVSourceIndicesKey] = sources
        return LMOutput(logits: sampledLogits(hidden, rows: rows), state: next)
    }

    func nextTokenLogits(
        _ input: LMInput.Text, cache: [KVCache]?, state: LMOutput.State?
    ) -> LMOutput {
        LMOutput(logits: sampledLogits(run(input.tokens, cache: cache).hidden, rows: 1))
    }

    /// LFM3's caches with rewindable convolution states, then the drafter's.
    func newCache(parameters: GenerateParameters?) throws -> [KVCache] {
        let caches = try base.newCache(parameters: parameters)
        // Same kind as LFM3's own full-attention layers, so a window or a
        // quantized cache applies to both.
        let context = caches[parts.firstFull]
        return zip(parts.layers, caches).map { layer, cache in
            guard case .convolution(let convolution) = layer.operator else { return cache }
            return CacheList(
                ConvolutionStatesCache(
                    slots: 1, stateLength: convolution.stateLength,
                    maximumRewind: Self.maximumRound))
        } + (0 ..< drafter.contextLayerCount).map { _ in context.copy() }
    }

    var loraLayers: [Module] { (base as? any LoRAModel)?.loraLayers ?? [] }
    var toolCallFormat: ToolCallFormat? { base.toolCallFormat }
    var reasoningConfig: ReasoningConfig? { base.reasoningConfig }

    func validate(tokenizer: any Tokenizer) throws { try base.validate(tokenizer: tokenizer) }

    // MARK: - Prompt

    /// Runs all of the prompt but its end, which the iterator evaluates to
    /// get the first token.
    func prepare(
        _ input: LMInput, cache: [KVCache], state: LMOutput.State?, prefill: PrefillParameters
    ) throws -> PrepareResult {
        // Processors of vision models return a batch of one.
        var tokens = input.text.tokens.reshaped(-1)
        // The session either continues its cache or starts with an empty one.
        var boundary: Int?
        var ids = [Int32]()
        checkpoint.reset()
        if cache[parts.firstFull].offset == 0, input.image == nil, input.video == nil {
            ids = tokens.asType(.int32).asArray(Int32.self)
            let restored = checkpoint.restore(for: ids, into: cache)?.tokens.count ?? 0
            boundary = checkpoint.position(in: ids, after: restored).map { $0 - restored }
            if restored > 0 {
                recentTokens = tokens[max(0, restored - keptTokenCount) ..< restored]
                    .asType(.int32)
                recentEnd = restored
                tokens = tokens[restored...]
            }
        }
        let embeddings = try media.take(for: input, tokens: tokens, model: base).map(embeddings)
        let total = tokens.size
        let stepSize = prefill.resolvedStepSize()
        // As the library does for a text model: a short prompt goes whole.
        guard embeddings != nil || boundary != nil || total > stepSize else {
            return .tokens(.init(tokens: tokens))
        }

        func feed(_ range: Range<Int>) {
            _ = run(
                tokens[range][.newAxis], embeddings: embeddings?[0..., range, 0...], cache: cache)
            asyncEval(cache.flatMap { $0.innerState() })
        }
        var consumed = 0
        if let boundary {
            consumed = try prefill.forEachChunk(total: boundary, reserving: 0, feed)
            if consumed < boundary { feed(consumed ..< boundary) }
            consumed = boundary
            checkpoint.save(ids[..<(ids.count - total + boundary)], cache: cache)
        }
        if embeddings != nil || total - consumed > stepSize {
            let start = consumed
            consumed += try prefill.forEachChunk(
                total: total - start, reserving: prefill.chunking == .remainder ? stepSize : 1
            ) { feed(($0.lowerBound + start) ..< ($0.upperBound + start)) }
        }
        if embeddings != nil, consumed < total - 1 {
            // The iterator sees tokens only, so no image may be left to it.
            // A prompt ends with the assistant's header.
            feed(consumed ..< (total - 1))
            consumed = total - 1
        }
        if consumed > 0 { eval(cache.flatMap { $0.innerState() }) }
        return .tokens(.init(tokens: tokens[consumed...]))
    }

    /// Embeddings of a prompt with its images in place.
    ///
    /// The library merges them inside `prepare` and does not return them, so
    /// the probe picks them up at the first layer. Nothing past that layer is
    /// ever evaluated: MLX is lazy, and the output and caches are dropped.
    private func embeddings(of input: LMInput) throws -> MLXArray {
        guard let probe = parts.probe else {
            throw DrafterError.incompatibleTarget("vision")
        }
        let merged = try probe.record {
            _ = try base.prepare(
                input, cache: try base.newCache(parameters: nil), state: nil,
                prefill: PrefillParameters(chunking: .unchunked))
        }
        eval(merged)
        return merged
    }

    // MARK: - Repetition penalty

    /// Logits of the last rows of the pass that has just run, penalized.
    private func sampledLogits(_ hidden: MLXArray, rows: Int) -> MLXArray {
        let logits = unembed(hidden[0..., (hidden.dim(1) - rows)..., 0...])
        guard let penalty, let recentTokens else { return logits }
        // Row by row, the `penaltyContextSize` inputs that end with it. Before
        // that many exist, the oldest one repeats, which changes nothing.
        let first = recentTokens.dim(0) - rows - penaltyContextSize + 1
        let positions = maximum(
            MLXArray(Int32(first)) + MLXArray(0 ..< Int32(rows))[0..., .newAxis]
                + MLXArray(0 ..< Int32(penaltyContextSize)),
            MLXArray(Int32(0)))
        let indices = recentTokens[positions][.newAxis].asType(.uint32)
        return putAlong(
            logits, indices,
            values: DraftRepetitionPenalty.penalized(
                takeAlong(logits, indices, axis: -1), by: penalty),
            axis: -1)
    }

    private func remember(_ tokens: MLXArray, cache: [KVCache]?) {
        guard penalty != nil, let cache else { return }
        let start = cache[parts.firstFull].offset
        let kept = recentTokens(before: start)
        let latest = tokens[0, 0...].asType(.int32)
        let all = kept.map { concatenated([$0, latest]) } ?? latest
        recentTokens =
            all.dim(0) > keptTokenCount ? all[(all.dim(0) - keptTokenCount)...] : all
        recentEnd = start + latest.dim(0)
    }

    /// A round may be rejected in full, so that many tokens more are kept.
    private var keptTokenCount: Int { penaltyContextSize + Self.maximumRound }

    /// Remembered tokens at positions below `position`.
    private func recentTokens(before position: Int) -> MLXArray? {
        guard let recentTokens else { return nil }
        let count = recentTokens.dim(0) - max(0, recentEnd - position)
        guard count > 0, position <= recentEnd else { return nil }
        return recentTokens[..<count]
    }

    /// The same penalty for the drafter, for a block that starts with `next` at `position`.
    func repetitionPenalty(before position: Int, next: MLXArray) -> DraftRepetitionPenalty? {
        guard let penalty else { return nil }
        let recent = recentTokens(before: position).map { concatenated([$0, next]) } ?? next
        return DraftRepetitionPenalty(
            penalty: penalty, contextSize: penaltyContextSize, recent: recent)
    }
}

extension LFM3DraftTarget: PreparedInputSplitting {
    func splitPreparedInput(_ input: LMInput, droppingFirst prefixTokenCount: Int) -> LMInput? {
        (base as? any PreparedInputSplitting)?
            .splitPreparedInput(input, droppingFirst: prefixTokenCount)
    }
}
