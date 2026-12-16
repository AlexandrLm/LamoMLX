import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN

/// Configuration for XHToken Spark-X2.6 (`spark2_5`) checkpoints.
///
/// Mirrors the PyTorch configuration: standard GQA attention with a headwise
/// output gate, a sliding/full hybrid layer schedule, and two RoPE parameter
/// groups (partial rotary factor 0.25 on full-attention layers).
nonisolated struct Spark25Configuration: Codable, Sendable {
    var hiddenSize: Int
    var hiddenLayers: Int
    var intermediateSize: Int
    var attentionHeads: Int
    var kvHeads: Int
    var headDim: Int
    var vocabularySize: Int
    var maxPositionEmbeddings: Int
    var rmsNormEps: Float
    var slidingWindow: Int
    var layerTypes: [String]
    var tieWordEmbeddings: Bool
    var attentionBias: Bool
    var mlpBias: Bool
    var hiddenAct: String
    var headwiseAttnOutputGate: Bool
    var gateAttnActMode: String
    var ropeParameters: RopeParameters

    nonisolated struct RopeParameters: Codable, Sendable {
        var fullAttention: Group
        var slidingAttention: Group

        nonisolated struct Group: Codable, Sendable {
            var partialRotaryFactor: Float
            var ropeTheta: Float

            enum CodingKeys: String, CodingKey {
                case partialRotaryFactor = "partial_rotary_factor"
                case ropeTheta = "rope_theta"
            }
        }

        enum CodingKeys: String, CodingKey {
            case fullAttention = "full_attention"
            case slidingAttention = "sliding_attention"
        }
    }

    enum CodingKeys: String, CodingKey {
        case hiddenSize = "hidden_size"
        case hiddenLayers = "num_hidden_layers"
        case intermediateSize = "intermediate_size"
        case attentionHeads = "num_attention_heads"
        case kvHeads = "num_key_value_heads"
        case headDim = "head_dim"
        case vocabularySize = "vocab_size"
        case maxPositionEmbeddings = "max_position_embeddings"
        case rmsNormEps = "rms_norm_eps"
        case slidingWindow = "sliding_window"
        case layerTypes = "layer_types"
        case tieWordEmbeddings = "tie_word_embeddings"
        case attentionBias = "attention_bias"
        case mlpBias = "mlp_bias"
        case hiddenAct = "hidden_act"
        case headwiseAttnOutputGate = "headwise_attn_output_gate"
        case gateAttnActMode = "gate_attn_act_mode"
        case ropeParameters = "rope_parameters"
    }

    init(
        hiddenSize: Int,
        hiddenLayers: Int,
        intermediateSize: Int,
        attentionHeads: Int,
        kvHeads: Int,
        headDim: Int,
        vocabularySize: Int,
        maxPositionEmbeddings: Int = 1_048_576,
        rmsNormEps: Float = 1e-6,
        slidingWindow: Int = 512,
        layerTypes: [String] = [],
        tieWordEmbeddings: Bool = true,
        attentionBias: Bool = false,
        mlpBias: Bool = false,
        hiddenAct: String = "gelu",
        headwiseAttnOutputGate: Bool = true,
        gateAttnActMode: String = "sigmoid",
        ropeParameters: RopeParameters = .default
    ) {
        self.hiddenSize = hiddenSize
        self.hiddenLayers = hiddenLayers
        self.intermediateSize = intermediateSize
        self.attentionHeads = attentionHeads
        self.kvHeads = kvHeads
        self.headDim = headDim
        self.vocabularySize = vocabularySize
        self.maxPositionEmbeddings = maxPositionEmbeddings
        self.rmsNormEps = rmsNormEps
        self.slidingWindow = slidingWindow
        self.layerTypes = layerTypes
        self.tieWordEmbeddings = tieWordEmbeddings
        self.attentionBias = attentionBias
        self.mlpBias = mlpBias
        self.hiddenAct = hiddenAct
        self.headwiseAttnOutputGate = headwiseAttnOutputGate
        self.gateAttnActMode = gateAttnActMode
        self.ropeParameters = ropeParameters
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hiddenSize = try container.decode(Int.self, forKey: .hiddenSize)
        hiddenLayers = try container.decode(Int.self, forKey: .hiddenLayers)
        intermediateSize = try container.decode(Int.self, forKey: .intermediateSize)
        attentionHeads = try container.decode(Int.self, forKey: .attentionHeads)
        kvHeads = try container.decodeIfPresent(Int.self, forKey: .kvHeads) ?? attentionHeads
        headDim = try container.decodeIfPresent(Int.self, forKey: .headDim)
            ?? (hiddenSize / attentionHeads)
        vocabularySize = try container.decode(Int.self, forKey: .vocabularySize)
        maxPositionEmbeddings =
            try container.decodeIfPresent(Int.self, forKey: .maxPositionEmbeddings) ?? 1_048_576
        rmsNormEps = try container.decodeIfPresent(Float.self, forKey: .rmsNormEps) ?? 1e-6
        slidingWindow = try container.decodeIfPresent(Int.self, forKey: .slidingWindow) ?? 512
        layerTypes = try container.decodeIfPresent([String].self, forKey: .layerTypes) ?? []
        tieWordEmbeddings =
            try container.decodeIfPresent(Bool.self, forKey: .tieWordEmbeddings) ?? true
        attentionBias = try container.decodeIfPresent(Bool.self, forKey: .attentionBias) ?? false
        mlpBias = try container.decodeIfPresent(Bool.self, forKey: .mlpBias) ?? false
        hiddenAct = try container.decodeIfPresent(String.self, forKey: .hiddenAct) ?? "gelu"
        headwiseAttnOutputGate =
            try container.decodeIfPresent(Bool.self, forKey: .headwiseAttnOutputGate) ?? true
        gateAttnActMode =
            try container.decodeIfPresent(String.self, forKey: .gateAttnActMode) ?? "sigmoid"
        ropeParameters =
            try container.decodeIfPresent(RopeParameters.self, forKey: .ropeParameters)
            ?? .default
    }

    /// Layer schedule used by Spark-X2.6: every fourth layer is full attention,
    /// the rest use a 512-token sliding window.
    var resolvedLayerTypes: [String] {
        if layerTypes.count == hiddenLayers { return layerTypes }
        return (0 ..< hiddenLayers).map { index in
            (index + 1) % 4 == 0 ? "full_attention" : "sliding_attention"
        }
    }
}

nonisolated extension Spark25Configuration.RopeParameters {
    static let `default` = Self(
        fullAttention: .init(partialRotaryFactor: 0.25, ropeTheta: 5_000_000),
        slidingAttention: .init(partialRotaryFactor: 1.0, ropeTheta: 10_000)
    )
}

/// Port of `XHToken/Spark-X2.6` (`Spark2_5ForCausalLM`).
///
/// The architecture is not part of `mlx-swift-lm`, so the app registers this
/// model under `spark2_5` with `LLMTypeRegistry` before loading weights.
nonisolated final class Spark25Attention: Module {
    let attentionHeads: Int
    let kvHeads: Int
    let headDim: Int
    let scale: Float
    let headwiseOutputGate: Bool
    let gateActivation: String

    @ModuleInfo(key: "q_k_v_proj") var qkvProj: Linear
    @ModuleInfo(key: "g_proj") var gProj: Linear?
    @ModuleInfo(key: "out_proj") var outProj: Linear

    let rope: RoPELayer

    init(_ args: Spark25Configuration, layerIndex: Int) {
        let layerType = args.resolvedLayerTypes[layerIndex]
        let isSliding = layerType == "sliding_attention"
        self.attentionHeads = args.attentionHeads
        self.kvHeads = args.kvHeads
        self.headDim = args.headDim
        self.scale = pow(Float(args.headDim), -0.5)
        self.headwiseOutputGate = args.headwiseAttnOutputGate
        self.gateActivation = args.gateAttnActMode

        let qDim = args.attentionHeads * args.headDim
        let kvDim = args.kvHeads * args.headDim
        self._qkvProj.wrappedValue = Linear(
            args.hiddenSize, qDim + 2 * kvDim, bias: args.attentionBias)
        if args.headwiseAttnOutputGate {
            self._gProj.wrappedValue = Linear(
                args.hiddenSize, args.attentionHeads, bias: args.attentionBias)
        }
        self._outProj.wrappedValue = Linear(
            qDim, args.hiddenSize, bias: args.attentionBias)

        let group = isSliding
            ? args.ropeParameters.slidingAttention
            : args.ropeParameters.fullAttention
        let rotaryDims = max(
            2, Int((Float(args.headDim) * group.partialRotaryFactor).rounded()) / 2 * 2)
        self.rope = RoPE(
            dimensions: rotaryDims,
            traditional: false,
            base: group.ropeTheta,
            scale: 1
        )
    }

    func callAsFunction(
        _ x: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?
    ) -> MLXArray {
        let (batch, length) = (x.dim(0), x.dim(1))
        let qDim = attentionHeads * headDim
        let kvDim = kvHeads * headDim

        let qkv = qkvProj(x)
        let parts = qkv.split(indices: [qDim, qDim + kvDim], axis: -1)
        var queries = parts[0].reshaped(batch, length, attentionHeads, headDim)
            .transposed(0, 2, 1, 3)
        var keys = parts[1].reshaped(batch, length, kvHeads, headDim)
            .transposed(0, 2, 1, 3)
        let values = parts[2].reshaped(batch, length, kvHeads, headDim)
            .transposed(0, 2, 1, 3)

        let offset = cache?.ropeOffset
        queries = applyRotaryPosition(rope, to: queries, offset: offset)
        keys = applyRotaryPosition(rope, to: keys, offset: offset)

        var output = attentionWithCacheUpdate(
            queries: queries,
            keys: keys,
            values: values,
            cache: cache,
            scale: scale,
            mask: mask
        )

        if let gProj {
            let gateScores = gProj(x)
                .reshaped(batch, length, attentionHeads, 1)
                .transposed(0, 2, 1, 3)
            let gate: MLXArray
            if headwiseOutputGate {
                gate = gateActivation == "silu"
                    ? silu(gateScores) : sigmoid(gateScores)
            } else {
                gate = MLXArray(1.0 as Float)
            }
            output = output * gate
        }

        output = output.transposed(0, 2, 1, 3).reshaped(batch, length, -1)
        return outProj(output)
    }
}

nonisolated final class Spark25MLP: Module, UnaryLayer {
    @ModuleInfo(key: "gate_proj") var gateProj: Linear
    @ModuleInfo(key: "up_proj") var upProj: Linear
    @ModuleInfo(key: "down_proj") var downProj: Linear

    init(_ args: Spark25Configuration) {
        precondition(args.hiddenAct == "gelu", "Spark-X2.6 supports gelu only")
        self._gateProj.wrappedValue = Linear(
            args.hiddenSize, args.intermediateSize, bias: args.mlpBias)
        self._upProj.wrappedValue = Linear(
            args.hiddenSize, args.intermediateSize, bias: args.mlpBias)
        self._downProj.wrappedValue = Linear(
            args.intermediateSize, args.hiddenSize, bias: args.mlpBias)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        downProj(gelu(gateProj(x)) * upProj(x))
    }
}

nonisolated final class Spark25DecoderLayer: Module {
    let isSliding: Bool

    @ModuleInfo(key: "self_attn") var selfAttention: Spark25Attention
    @ModuleInfo(key: "mlp") var mlp: Spark25MLP
    @ModuleInfo(key: "input_layernorm") var inputLayerNorm: RMSNorm
    @ModuleInfo(key: "post_attention_layernorm") var postAttentionLayerNorm: RMSNorm

    init(_ args: Spark25Configuration, layerIndex: Int) {
        self.isSliding = args.resolvedLayerTypes[layerIndex] == "sliding_attention"
        self._selfAttention.wrappedValue = Spark25Attention(args, layerIndex: layerIndex)
        self._mlp.wrappedValue = Spark25MLP(args)
        self._inputLayerNorm.wrappedValue = RMSNorm(
            dimensions: args.hiddenSize, eps: args.rmsNormEps)
        self._postAttentionLayerNorm.wrappedValue = RMSNorm(
            dimensions: args.hiddenSize, eps: args.rmsNormEps)
    }

    func callAsFunction(
        _ x: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?
    ) -> MLXArray {
        var residual = selfAttention(inputLayerNorm(x), mask: mask, cache: cache)
        let hidden = x + residual
        residual = mlp(postAttentionLayerNorm(hidden))
        return hidden + residual
    }
}

nonisolated final class Spark25ModelInner: Module {
    let configuration: Spark25Configuration

    @ModuleInfo(key: "embedding") var embedding: Embedding
    @ModuleInfo(key: "layers") var layers: [Spark25DecoderLayer]
    @ModuleInfo(key: "norm") var norm: RMSNorm

    init(_ args: Spark25Configuration) {
        precondition(args.vocabularySize > 0 && args.hiddenLayers > 0)
        self.configuration = args
        self._embedding.wrappedValue = Embedding(
            embeddingCount: args.vocabularySize, dimensions: args.hiddenSize)
        self._layers.wrappedValue = (0 ..< args.hiddenLayers).map {
            Spark25DecoderLayer(args, layerIndex: $0)
        }
        self._norm.wrappedValue = RMSNorm(
            dimensions: args.hiddenSize, eps: args.rmsNormEps)
    }

    func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
        var hidden = embedding(inputs)

        // One mask per attention kind is enough: every full layer shares the
        // causal mask and every sliding layer shares the windowed mask.
        var fullMask: MLXFast.ScaledDotProductAttentionMaskMode?
        var slidingMask: MLXFast.ScaledDotProductAttentionMaskMode?
        for (index, layer) in layers.enumerated() {
            let mask: MLXFast.ScaledDotProductAttentionMaskMode
            if layer.isSliding {
                if let slidingMask {
                    mask = slidingMask
                } else {
                    mask = createAttentionMask(
                        h: hidden, cache: cache?[index], windowSize: configuration.slidingWindow)
                    slidingMask = mask
                }
            } else if let fullMask {
                mask = fullMask
            } else {
                mask = createAttentionMask(h: hidden, cache: cache?[index])
                fullMask = mask
            }
            hidden = layer(hidden, mask: mask, cache: cache?[index])
        }
        return norm(hidden)
    }
}

nonisolated final class Spark25Model: Module, LLMModel, KVCacheDimensionProvider {
    let vocabularySize: Int
    let kvHeads: [Int]
    let model: Spark25ModelInner
    let configuration: Spark25Configuration

    @ModuleInfo(key: "lm_head") var lmHead: Linear?

    var kvCacheStart: KVCacheStart {
        .compressed(headDim: configuration.headDim)
    }

    init(_ args: Spark25Configuration) {
        self.configuration = args
        self.vocabularySize = args.vocabularySize
        self.kvHeads = Array(repeating: args.kvHeads, count: args.hiddenLayers)
        self.model = Spark25ModelInner(args)
        if !args.tieWordEmbeddings {
            self._lmHead.wrappedValue = Linear(
                args.hiddenSize, args.vocabularySize, bias: false)
        }
    }

    private func project(_ hidden: MLXArray) -> MLXArray {
        if let lmHead {
            return lmHead(hidden)
        }
        return model.embedding.asLinear(hidden)
    }

    func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
        project(model(inputs, cache: cache))
    }

    func callAsFunction(
        _ input: LMInput.Text, cache: [KVCache]?, state: LMOutput.State?
    ) -> LMOutput {
        .init(logits: callAsFunction(input.tokens, cache: cache))
    }

    func nextTokenLogits(
        _ input: LMInput.Text, cache: [KVCache]?, state: LMOutput.State?
    ) -> LMOutput {
        let hidden = model(input.tokens, cache: cache)
        // Only the final row is sampled. Projecting it alone matters during
        // prefill: the vocabulary has 131 072 rows.
        let last = hidden.dim(1) > 1
            ? hidden[0..., (hidden.dim(1) - 1)..., 0...]
            : hidden
        return .init(logits: project(last))
    }

    /// Chunked prefill that never projects prompt tokens through the LM head.
    func prepare(
        _ input: LMInput, cache: [KVCache], state: LMOutput.State?, prefill: PrefillParameters
    ) throws -> PrepareResult {
        let stepSize = prefill.resolvedStepSize()
        let tokens = input.text
        let total = tokens.tokens.size

        guard total > stepSize else { return .tokens(tokens) }

        var processed = 0
        try withPreparedCache(cache, lengths: tokens.sequenceLengths) {
            processed = try prefill.forEachChunk(
                total: total, reserving: prefill.chunking == .remainder ? stepSize : 1
            ) { range in
                let chunk = tokens[.newAxis, range]
                _ = model(chunk.tokens, cache: cache.isEmpty ? nil : cache)
                asyncEval(cache)
            }
            if processed > 0 {
                eval(cache)
            }
        }
        return .tokens(tokens[processed...])
    }

    func newCache(parameters: GenerateParameters?) throws -> [KVCache] {
        try model.layers.map { layer in
            try makeHybridAttentionKVCache(
                parameters: parameters,
                slidingWindow: configuration.slidingWindow,
                usesSlidingWindow: layer.isSliding,
                start: kvCacheStart
            )
        }
    }

    func sanitize(weights: [String: MLXArray]) throws -> [String: MLXArray] {
        var sanitized = weights.filter { !$0.key.contains("rotary_emb.inv_freq") }
        if configuration.tieWordEmbeddings {
            sanitized = sanitized.filter { key, _ in
                !key.split(separator: ".").contains("lm_head")
            }
        }
        return sanitized
    }
}

nonisolated extension Spark25Model: LoRAModel {
    var loraLayers: [Module] { model.layers }
}

nonisolated extension Spark25Model {
    /// Spark prompts GLM4-style `<arg_key>/<arg_value>` calls and has a
    /// `<think>`/`</think>` channel toggled by `enable_thinking`.
    var toolCallFormat: ToolCallFormat? { .glm4 }

    var reasoningConfig: ReasoningConfig? { SparkReasoningProtocol.config }
}

nonisolated enum SparkReasoningProtocol {
    static let config = ReasoningConfig(
        startDelimiter: "<think>",
        endDelimiter: "</think>",
        promptStrategy: .templateFlag(key: "enable_thinking", defaultOn: true),
        isSpecialToken: false,
        implicitEndDelimiters: ["<tool_call>"]
    )
}
