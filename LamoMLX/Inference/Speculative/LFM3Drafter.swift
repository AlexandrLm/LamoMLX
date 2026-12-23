import Foundation
import MLX
import MLXLMCommon
import MLXNN

/// `config.json` of Liquid AI's LFM3-1.7B drafters. DSpark and DFlash2 share
/// the backbone and differ in how a block turns into tokens.
nonisolated struct LFM3DrafterConfiguration: Decodable, Sendable {
    nonisolated struct Block: Decodable, Sendable {
        let maskTokenID: Int
        let targetLayerIDs: [Int]
        let convKernelSize: Int?
        let convGroupSize: Int?
        let selectorRank: Int?
        let selectorTopK: Int?

        enum CodingKeys: String, CodingKey {
            case maskTokenID = "mask_token_id"
            case targetLayerIDs = "target_layer_ids"
            case convKernelSize = "conv_kernel_size"
            case convGroupSize = "conv_group_size"
            case selectorRank = "selector_rank"
            case selectorTopK = "selector_top_k"
        }
    }

    nonisolated struct Quantization: Decodable, Sendable {
        let groupSize: Int
        let bits: Int

        enum CodingKeys: String, CodingKey {
            case groupSize = "group_size"
            case bits
        }
    }

    let architectures: [String]
    let hiddenSize: Int
    let intermediateSize: Int
    let hiddenLayers: Int
    let attentionHeads: Int
    let kvHeads: Int
    let headDim: Int
    let vocabularySize: Int
    let rmsNormEps: Float
    let ropeTheta: Float
    let ropeIsNeoxStyle: Bool
    let blockSize: Int
    let block: Block
    let markovRank: Int?
    let quantization: Quantization?

    enum CodingKeys: String, CodingKey {
        case architectures
        case hiddenSize = "hidden_size"
        case intermediateSize = "intermediate_size"
        case hiddenLayers = "num_hidden_layers"
        case attentionHeads = "num_attention_heads"
        case kvHeads = "num_key_value_heads"
        case headDim = "head_dim"
        case vocabularySize = "vocab_size"
        case rmsNormEps = "rms_norm_eps"
        case ropeTheta = "rope_theta"
        case ropeIsNeoxStyle = "rope_is_neox_style"
        case blockSize = "block_size"
        case block = "dflash_config"
        case markovRank = "markov_rank"
        case quantization
    }

    /// The drafter family, or an error for a checkpoint this port cannot run.
    func resolvedArchitecture() throws -> DraftModel.Architecture {
        guard
            let architecture = DraftModel.Architecture.lfm3.first(where: {
                architectures.contains($0.configurationName)
            })
        else {
            throw DrafterError.unsupported("architectures \(architectures)")
        }
        guard hiddenSize > 0, hiddenLayers > 0, blockSize > 1, kvHeads > 0,
            attentionHeads.isMultiple(of: kvHeads),
            block.targetLayerIDs == block.targetLayerIDs.sorted(),
            Set(block.targetLayerIDs).count == block.targetLayerIDs.count,
            !block.targetLayerIDs.isEmpty,
            (0 ..< vocabularySize).contains(block.maskTokenID)
        else {
            throw DrafterError.unsupported("inconsistent dimensions")
        }
        switch architecture {
        case .dspark:
            guard let markovRank, markovRank > 0 else {
                throw DrafterError.unsupported("missing markov_rank")
            }
        case .dflash2:
            guard let kernel = block.convKernelSize, kernel > 0,
                let group = block.convGroupSize, group > 0, hiddenSize.isMultiple(of: group),
                let rank = block.selectorRank, rank > 0,
                let topK = block.selectorTopK, topK > 0, topK < vocabularySize
            else {
                throw DrafterError.unsupported("missing DFlash2 parameters")
            }
        case .mtp:
            throw DrafterError.unsupported("architectures \(architectures)")
        }
        return architecture
    }
}

nonisolated enum DrafterError: LocalizedError {
    case unsupported(String)
    case incompatibleTarget(String)
    case notDownloaded

    var errorDescription: String? {
        switch self {
        case .unsupported(let detail):
            String(localized: "Файлы ускорителя не подходят этой версии приложения: \(detail)")
        case .incompatibleTarget(let detail):
            String(localized: "Ускоритель не подходит к загруженной модели: \(detail)")
        case .notDownloaded:
            String(localized: "Ускоритель не скачан.")
        }
    }
}

// MARK: - Layers

nonisolated private final class DrafterAttention: Module {
    let heads: Int
    let kvHeads: Int
    let scale: Float

    @ModuleInfo(key: "q_proj") var qProj: Linear
    @ModuleInfo(key: "k_proj") var kProj: Linear
    @ModuleInfo(key: "v_proj") var vProj: Linear
    @ModuleInfo(key: "o_proj") var oProj: Linear
    @ModuleInfo(key: "q_norm") var qNorm: RMSNorm
    @ModuleInfo(key: "k_norm") var kNorm: RMSNorm

    let rope: RoPE

    init(_ args: LFM3DrafterConfiguration) {
        heads = args.attentionHeads
        kvHeads = args.kvHeads
        scale = pow(Float(args.headDim), -0.5)
        let hidden = args.hiddenSize
        _qProj.wrappedValue = Linear(hidden, heads * args.headDim, bias: false)
        _kProj.wrappedValue = Linear(hidden, kvHeads * args.headDim, bias: false)
        _vProj.wrappedValue = Linear(hidden, kvHeads * args.headDim, bias: false)
        _oProj.wrappedValue = Linear(heads * args.headDim, hidden, bias: false)
        _qNorm.wrappedValue = RMSNorm(dimensions: args.headDim, eps: args.rmsNormEps)
        _kNorm.wrappedValue = RMSNorm(dimensions: args.headDim, eps: args.rmsNormEps)
        // `rope_is_neox_style: false` rotates adjacent pairs.
        rope = RoPE(
            dimensions: args.headDim, traditional: !args.ropeIsNeoxStyle, base: args.ropeTheta)
    }

    func keysAndValues(_ x: MLXArray, offset: Int) -> (MLXArray, MLXArray) {
        let (batch, length) = (x.dim(0), x.dim(1))
        let keys = kNorm(kProj(x).reshaped(batch, length, kvHeads, -1)).transposed(0, 2, 1, 3)
        let values = vProj(x).reshaped(batch, length, kvHeads, -1).transposed(0, 2, 1, 3)
        return (rope(keys, offset: offset), values)
    }

    /// Not causal: every drafted position sees the whole context and the
    /// whole block.
    func callAsFunction(_ x: MLXArray, context: (MLXArray, MLXArray), offset: Int) -> MLXArray {
        let (batch, length) = (x.dim(0), x.dim(1))
        let queries = rope(
            qNorm(qProj(x).reshaped(batch, length, heads, -1)).transposed(0, 2, 1, 3),
            offset: offset)
        let (keys, values) = keysAndValues(x, offset: offset)
        let output = MLXFast.scaledDotProductAttention(
            queries: queries,
            keys: concatenated([context.0, keys], axis: 2),
            values: concatenated([context.1, values], axis: 2),
            scale: scale,
            mask: .none)
        return oProj(output.transposed(0, 2, 1, 3).reshaped(batch, length, -1))
    }
}

nonisolated private final class DrafterMLP: Module {
    @ModuleInfo(key: "gate_proj") var gate: Linear
    @ModuleInfo(key: "up_proj") var up: Linear
    @ModuleInfo(key: "down_proj") var down: Linear

    init(_ args: LFM3DrafterConfiguration) {
        _gate.wrappedValue = Linear(args.hiddenSize, args.intermediateSize, bias: false)
        _up.wrappedValue = Linear(args.hiddenSize, args.intermediateSize, bias: false)
        _down.wrappedValue = Linear(args.intermediateSize, args.hiddenSize, bias: false)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        down(silu(gate(x)) * up(x))
    }
}

/// DFlash2's causal convolution inside a block. One set of predicted kernels
/// is applied before a sublayer and another after it.
nonisolated private final class DrafterDynamicConv: Module {
    let taps: Int
    let group: Int

    @ParameterInfo(key: "base_kernel") var baseKernel: MLXArray
    @ModuleInfo(key: "kernel_projection") var kernelProjection: Linear

    init(hiddenSize: Int, taps: Int, group: Int) {
        self.taps = taps
        self.group = group
        _baseKernel.wrappedValue = MLXArray.zeros([2, taps, hiddenSize])
        _kernelProjection.wrappedValue = Linear(
            hiddenSize, 2 * taps * (hiddenSize / group), bias: false)
    }

    func wrap(_ x: MLXArray, _ sublayer: (MLXArray) -> MLXArray) -> MLXArray {
        let kernel = kernelProjection(x).reshaped(x.dim(0), x.dim(1), 2, taps, -1)
        return apply(sublayer(apply(x, kernel: kernel, stage: 0)), kernel: kernel, stage: 1)
    }

    private func apply(_ x: MLXArray, kernel: MLXArray, stage: Int) -> MLXArray {
        var sum: MLXArray?
        for tap in 0 ..< taps {
            let shifted =
                tap == 0
                ? x
                : concatenated(
                    [MLXArray.zeros(like: x[0..., ..<tap, 0...]), x[0..., ..<(x.dim(1) - tap), 0...]],
                    axis: 1)
            let weight =
                baseKernel[stage, tap]
                + repeated(kernel[0..., 0..., stage, tap, 0...], count: group, axis: -1)
            let term = weight * shifted
            sum = sum.map { $0 + term } ?? term
        }
        return sum!
    }
}

nonisolated private final class DrafterLayer: Module {
    @ModuleInfo(key: "self_attn") var attention: DrafterAttention
    @ModuleInfo(key: "mlp") var mlp: DrafterMLP
    @ModuleInfo(key: "input_layernorm") var inputNorm: RMSNorm
    @ModuleInfo(key: "post_attention_layernorm") var postAttentionNorm: RMSNorm
    @ModuleInfo(key: "attention_conv") var attentionConv: DrafterDynamicConv?
    @ModuleInfo(key: "mlp_conv") var mlpConv: DrafterDynamicConv?

    init(_ args: LFM3DrafterConfiguration, architecture: DraftModel.Architecture) {
        _attention.wrappedValue = DrafterAttention(args)
        _mlp.wrappedValue = DrafterMLP(args)
        _inputNorm.wrappedValue = RMSNorm(dimensions: args.hiddenSize, eps: args.rmsNormEps)
        _postAttentionNorm.wrappedValue = RMSNorm(
            dimensions: args.hiddenSize, eps: args.rmsNormEps)
        if architecture == .dflash2, let taps = args.block.convKernelSize,
            let group = args.block.convGroupSize
        {
            _attentionConv.wrappedValue = DrafterDynamicConv(
                hiddenSize: args.hiddenSize, taps: taps, group: group)
            _mlpConv.wrappedValue = DrafterDynamicConv(
                hiddenSize: args.hiddenSize, taps: taps, group: group)
        }
    }

    func callAsFunction(_ x: MLXArray, context: (MLXArray, MLXArray), offset: Int) -> MLXArray {
        let attend = { (h: MLXArray) in self.attention(h, context: context, offset: offset) }
        let feed = { (h: MLXArray) in self.mlp(h) }

        let normed = inputNorm(x)
        let h = x + (attentionConv.map { $0.wrap(normed, attend) } ?? attend(normed))
        let normedAttention = postAttentionNorm(h)
        return h + (mlpConv.map { $0.wrap(normedAttention, feed) } ?? feed(normedAttention))
    }
}

/// DSpark: shifts the logits of a position by the token chosen before it.
nonisolated private final class DrafterMarkovHead: Module {
    @ModuleInfo(key: "markov_w1") var previous: Embedding
    @ModuleInfo(key: "markov_w2") var projection: Linear

    init(vocabularySize: Int, rank: Int) {
        _previous.wrappedValue = Embedding(embeddingCount: vocabularySize, dimensions: rank)
        _projection.wrappedValue = Linear(rank, vocabularySize, bias: false)
    }

    func bias(after token: MLXArray) -> MLXArray {
        projection(previous(token))
    }
}

/// DFlash2: picks one of the best candidates of a position given the
/// previous choice.
nonisolated private final class DrafterSelector: Module {
    let topK: Int

    @ModuleInfo(key: "predecessor_codebook") var predecessor: Embedding
    @ModuleInfo(key: "successor_codebook") var successor: Embedding
    @ModuleInfo(key: "hidden_projection") var hiddenProjection: Linear

    init(hiddenSize: Int, vocabularySize: Int, rank: Int, topK: Int) {
        self.topK = topK
        _predecessor.wrappedValue = Embedding(embeddingCount: vocabularySize, dimensions: rank)
        _successor.wrappedValue = Embedding(embeddingCount: vocabularySize, dimensions: rank)
        _hiddenProjection.wrappedValue = Linear(hiddenSize, rank, bias: false)
    }
}

// MARK: - Model

/// Liquid AI's DSpark or DFlash2 drafter for LFM3-1.7B.
///
/// `LFM2DSparkDraftModel` in `mlx-swift-lm` accepts only LFM2 targets and has
/// no DFlash2, so the app ports both. The drafter reads the outputs of five
/// LFM3 layers. Here they are turned into keys and values during the target's
/// own forward pass and live in the target's cache (see `LFM3DraftTarget`),
/// so the drafter keeps no state of its own: rewinds, prompt checkpoints and
/// later chat turns work through the library's usual cache handling.
nonisolated final class LFM3Drafter: Module, MTPDrafterModel {
    let configuration: LFM3DrafterConfiguration
    let architecture: DraftModel.Architecture

    @ModuleInfo(key: "layers") private var layers: [DrafterLayer]
    @ModuleInfo(key: "norm") private var norm: RMSNorm
    @ModuleInfo(key: "hidden_norm") private var contextNorm: RMSNorm
    @ModuleInfo(key: "fc") private var contextProjection: Linear
    @ModuleInfo(key: "markov_head") private var markovHead: DrafterMarkovHead?
    @ModuleInfo(key: "candidate_selector") private var selector: DrafterSelector?

    init(_ args: LFM3DrafterConfiguration) throws {
        let architecture = try args.resolvedArchitecture()
        self.configuration = args
        self.architecture = architecture
        _layers.wrappedValue = (0 ..< args.hiddenLayers).map { _ in
            DrafterLayer(args, architecture: architecture)
        }
        _norm.wrappedValue = RMSNorm(dimensions: args.hiddenSize, eps: args.rmsNormEps)
        _contextNorm.wrappedValue = RMSNorm(dimensions: args.hiddenSize, eps: args.rmsNormEps)
        _contextProjection.wrappedValue = Linear(
            args.hiddenSize * args.block.targetLayerIDs.count, args.hiddenSize, bias: false)
        switch architecture {
        case .dspark:
            _markovHead.wrappedValue = DrafterMarkovHead(
                vocabularySize: args.vocabularySize, rank: args.markovRank ?? 0)
        case .dflash2:
            _selector.wrappedValue = DrafterSelector(
                hiddenSize: args.hiddenSize, vocabularySize: args.vocabularySize,
                rank: args.block.selectorRank ?? 0, topK: args.block.selectorTopK ?? 0)
        case .mtp:
            throw DrafterError.unsupported("architectures \(args.architectures)")
        }
        super.init()
    }

    /// Reads a checkpoint folder with `config.json` and `model.safetensors`.
    static func load(from directory: URL) throws -> LFM3Drafter {
        let data = try Data(contentsOf: directory.appendingPathComponent("config.json"))
        let configuration = try JSONDecoder().decode(LFM3DrafterConfiguration.self, from: data)
        let drafter = try LFM3Drafter(configuration)
        // The confidence head predicts how long a DSpark draft will survive;
        // the app verifies a fixed number of tokens and does not need it.
        let weights = try loadArrays(url: directory.appendingPathComponent("model.safetensors"))
            .filter { !$0.key.hasPrefix("confidence_head.") }
        if let quantization = configuration.quantization {
            quantize(model: drafter, groupSize: quantization.groupSize, bits: quantization.bits) {
                path, _ in weights["\(path).scales"] != nil
            }
        }
        try drafter.update(
            parameters: ModuleParameters.unflattened(weights), verify: [.all])
        drafter.train(false)
        eval(drafter.parameters())
        return drafter
    }

    // MARK: Context

    var contextLayerCount: Int { layers.count }

    /// Appends the tapped target layers to the drafter's caches and returns
    /// the keys and values each drafter layer attends to.
    func extendContext(
        _ taps: [MLXArray], caches: ArraySlice<KVCache>
    ) -> [(MLXArray, MLXArray)] {
        let projected = contextNorm(contextProjection(concatenated(taps, axis: -1)))
        return zip(layers, caches).map { layer, cache in
            let (keys, values) = layer.attention.keysAndValues(projected, offset: cache.offset)
            return cache.update(keys: keys, values: values)
        }
    }

    /// Key of a drafter layer in the state the target emits. The library
    /// requires an entry called `full_attention`.
    static func contextKey(_ layer: Int) -> String {
        layer == 0 ? "full_attention" : "drafter.\(layer)"
    }

    // MARK: MTPDrafterModel

    /// The block includes the token the target has just produced. DSpark
    /// predicts from that position too, DFlash2 only from the masks after it.
    var maximumBlockSize: Int? {
        architecture == .dspark ? configuration.blockSize + 1 : configuration.blockSize
    }

    var requiresSharedTargetKV: Bool { true }
    var requiresPromptPrefill: Bool { false }
    var targetLayerIds: [Int]? { configuration.block.targetLayerIDs }

    func validateCompatibility(with target: any LanguageModel) throws {
        guard let target = target as? LFM3DraftTarget, target.drafter === self else {
            throw MTPDrafterCompatibilityError.incompatibleTarget(
                drafter: "LFM3Drafter", expected: "the LFM3DraftTarget built for this drafter",
                actual: String(describing: type(of: target)))
        }
    }

    /// Takes the likeliest tokens and never draws from `sampler`: the verifier
    /// then keeps a draft with the probability LFM3 gives it, so the answer
    /// still follows LFM3's distribution. Drawing was no faster at any
    /// temperature from 0.1 to 0.8.
    func draftBlock(
        target: any LanguageModel,
        lastToken: MLXArray,
        lastHidden: MLXArray,
        sharedKV: [String: (MLXArray, MLXArray)],
        positionDeltas: MLXArray?,
        queryOffset: Int,
        blockSize: Int,
        sampler: any LogitSampler
    ) -> MLXArray {
        guard let target = target as? LFM3DraftTarget else {
            preconditionFailure("LFM3Drafter requires LFM3DraftTarget")
        }
        let count = blockSize - 1
        let anchor = lastToken.reshaped(1).asType(.int32)
        // The block always has its trained size, however few drafts are used.
        let masks = MLXArray.full(
            [configuration.blockSize - 1],
            values: MLXArray(Int32(configuration.block.maskTokenID)), dtype: .int32)
        var hidden = target.embed(concatenated([anchor, masks])[.newAxis])
        for (index, layer) in layers.enumerated() {
            guard let context = sharedKV[Self.contextKey(index)] else {
                preconditionFailure("LFM3DraftTarget did not emit drafter layer \(index)")
            }
            hidden = layer(hidden, context: context, offset: queryOffset)
        }
        hidden = norm(hidden)

        var penalty = target.repetitionPenalty(before: queryOffset, next: anchor)
        switch architecture {
        case .dspark:
            return dsparkTokens(
                hidden[0, ..<count, 0...], anchor: anchor, count: count, target: target,
                penalty: &penalty)
        case .dflash2:
            return dflash2Tokens(
                hidden[0, 1 ..< (count + 1), 0...], anchor: anchor, count: count, target: target,
                penalty: &penalty)
        case .mtp:
            preconditionFailure("LFM3Drafter does not run MTP heads")
        }
    }

    private func dsparkTokens(
        _ hidden: MLXArray, anchor: MLXArray, count: Int, target: LFM3DraftTarget,
        penalty: inout DraftRepetitionPenalty?
    ) -> MLXArray {
        let markovHead = markovHead!
        let logits = target.unembed(hidden)
        var previous = anchor
        var tokens = [MLXArray]()
        tokens.reserveCapacity(count)
        for index in 0 ..< count {
            var row = logits[index ..< (index + 1), 0...] + markovHead.bias(after: previous)
            row = penalty?.apply(to: row) ?? row
            previous = argMax(row, axis: -1).asType(.int32)
            penalty?.append(previous)
            tokens.append(previous)
        }
        return concatenated(tokens)[.newAxis]
    }

    private func dflash2Tokens(
        _ hidden: MLXArray, anchor: MLXArray, count: Int, target: LFM3DraftTarget,
        penalty: inout DraftRepetitionPenalty?
    ) -> MLXArray {
        let selector = selector!
        let logits = target.unembed(hidden)
        let vocabulary = logits.dim(-1)
        let candidates = argPartition(logits, kth: vocabulary - selector.topK, axis: -1)[
            0..., (vocabulary - selector.topK)...
        ].asType(.int32)
        let scores = takeAlong(logits, candidates, axis: -1)
        let projected = selector.hiddenProjection(hidden)
        let successors = selector.successor(candidates)
        var previous = anchor
        var tokens = [MLXArray]()
        tokens.reserveCapacity(count)
        for index in 0 ..< count {
            let options = candidates[index]
            let pair =
                (selector.predecessor(previous) * projected[index ..< (index + 1), 0...]
                * successors[index]).sum(axis: -1)
            var score = scores[index] + pair
            score = penalty?.apply(to: score, candidates: options) ?? score
            previous = options[argMax(score, axis: -1, keepDims: true)]
            penalty?.append(previous)
            tokens.append(previous)
        }
        return concatenated(tokens)[.newAxis]
    }
}

/// The repetition penalty of `LFM3DraftTarget`, repeated for drafts: a
/// drafter without it would keep proposing words the verifier must reject.
nonisolated struct DraftRepetitionPenalty {
    let penalty: Float
    let contextSize: Int
    private var recent: MLXArray

    /// - Parameter recent: token ids `[N]`, oldest first.
    init(penalty: Float, contextSize: Int, recent: MLXArray) {
        self.penalty = penalty
        self.contextSize = contextSize
        self.recent = Self.trimmed(recent, to: contextSize)
    }

    private static func trimmed(_ tokens: MLXArray, to size: Int) -> MLXArray {
        tokens.dim(0) > size ? tokens[(tokens.dim(0) - size)...] : tokens
    }

    mutating func append(_ token: MLXArray) {
        recent = Self.trimmed(concatenated([recent, token]), to: contextSize)
    }

    static func penalized(_ logits: MLXArray, by penalty: Float) -> MLXArray {
        which(logits .< 0, logits * penalty, logits / penalty)
    }

    /// Full rows `[1, V]`, the way `RepetitionContext` does it.
    func apply(to logits: MLXArray) -> MLXArray {
        let indices = recent[.newAxis].asType(.uint32)
        let selected = takeAlong(logits, indices, axis: -1)
        return putAlong(logits, indices, values: Self.penalized(selected, by: penalty), axis: -1)
    }

    /// Scores `[K]` of candidate ids `[K]`.
    func apply(to scores: MLXArray, candidates: MLXArray) -> MLXArray {
        let isRecent = (candidates[0..., .newAxis] .== recent[.newAxis]).any(axis: -1)
        return which(isRecent, Self.penalized(scores, by: penalty), scores)
    }
}
