import Foundation
import MLX
import MLXLMCommon
import MLXVLM
import MLXNN

/// The LFM3-VL vision encoder: a gated-convolution / bidirectional-attention
/// stack over merged image patches.
///
/// Ported from `modeling_lfm3_vl.py` in the checkpoint. Only still images are
/// supported (`t = 1` in every ``THW``): patches are laid out block-major, the
/// way the reference `Lfm3VlImageProcessor` emits them.
nonisolated final class LFM3VLVisionTower: Module {
    let configuration: LFM3VLConfiguration.VisionConfiguration
    let mergeSize: Int
    let headDim: Int

    @ModuleInfo(key: "patchifier") var patchifier: Linear
    @ModuleInfo(key: "embedding_norm") var embeddingNorm: RMSNorm
    let layers: [LFM3VLVisionLayer]

    init(_ configuration: LFM3VLConfiguration.VisionConfiguration) {
        self.configuration = configuration
        self.mergeSize = configuration.spatialMergeSize
        self.headDim = configuration.hiddenSize / configuration.numAttentionHeads

        let patchDimension =
            configuration.inChannels * configuration.temporalPatchSize
            * configuration.patchSize * configuration.patchSize
        self._patchifier.wrappedValue = Linear(
            patchDimension, configuration.hiddenSize, bias: false)
        self._embeddingNorm.wrappedValue = RMSNorm(
            dimensions: configuration.hiddenSize, eps: configuration.normEps)
        self.layers = (0 ..< configuration.numHiddenLayers).map { index in
            LFM3VLVisionLayer(configuration, layerIndex: index)
        }
    }

    /// Encodes every image and projects its tokens into the text embedding
    /// space. `pixels` holds the images' patches concatenated along axis 0.
    func features(
        pixels: MLXArray,
        frames: [THW],
        projector: LFM3VLProjector
    ) throws -> MLXArray {
        var outputs: [MLXArray] = []
        var offset = 0

        for frame in frames {
            guard frame.t == 1 else {
                throw VLMError.processing("LFM3-VL supports still images only (t = 1)")
            }
            let height = frame.h
            let width = frame.w
            guard height > 0, width > 0,
                height % mergeSize == 0, width % mergeSize == 0
            else {
                throw VLMError.processing(
                    "Image grid \(height)x\(width) is not divisible by the merge size \(mergeSize)"
                )
            }

            let count = height * width
            guard offset + count <= pixels.dim(0) else {
                throw VLMError.processing("Image patches do not match the image grid")
            }

            var hidden = patchifier(pixels[offset ..< (offset + count)])
            hidden = embeddingNorm(hidden)

            let (cos, sin) = rotaryEmbeddings(
                count: count, height: height, width: width)
            for layer in layers {
                hidden = layer(
                    hidden, cos: cos, sin: sin, gridHeight: height, gridWidth: width)
            }

            outputs.append(projector(hidden))
            offset += count
        }

        guard offset == pixels.dim(0), !outputs.isEmpty else {
            throw VLMError.processing("Image patch count does not match the image grid")
        }
        return outputs.count == 1 ? outputs[0] : concatenated(outputs, axis: 0)
    }

    /// Axial 2-D RoPE over the merge-block-major patch order.
    ///
    /// The reference composes `[h_freqs, w_freqs]` and repeats it twice, so the
    /// full head is rotated even though the frequencies only cover half of it.
    private func rotaryEmbeddings(
        count: Int, height: Int, width: Int
    ) -> (cos: MLXArray, sin: MLXArray) {
        let half = headDim / 2
        let frequencyCount = half / 2
        let spatial = Float(half)
        let theta = configuration.ropeParameters.ropeTheta

        var inverseFrequencies = [Float](repeating: 0, count: frequencyCount)
        for index in 0 ..< frequencyCount {
            inverseFrequencies[index] = 1 / pow(theta, Float(2 * index) / spatial)
        }

        var cosValues = [Float](repeating: 0, count: count * headDim)
        var sinValues = [Float](repeating: 0, count: count * headDim)
        var patch = 0

        for blockRow in 0 ..< (height / mergeSize) {
            for blockColumn in 0 ..< (width / mergeSize) {
                for innerRow in 0 ..< mergeSize {
                    for innerColumn in 0 ..< mergeSize {
                        let row = blockRow * mergeSize + innerRow
                        let column = blockColumn * mergeSize + innerColumn
                        let base = patch * headDim

                        for index in 0 ..< frequencyCount {
                            let rowAngle = Float(row) * inverseFrequencies[index]
                            let columnAngle = Float(column) * inverseFrequencies[index]
                            let rowCos = cos(rowAngle)
                            let rowSin = sin(rowAngle)
                            let columnCos = cos(columnAngle)
                            let columnSin = sin(columnAngle)

                            cosValues[base + index] = rowCos
                            cosValues[base + frequencyCount + index] = columnCos
                            cosValues[base + half + index] = rowCos
                            cosValues[base + half + frequencyCount + index] = columnCos

                            sinValues[base + index] = rowSin
                            sinValues[base + frequencyCount + index] = columnSin
                            sinValues[base + half + index] = rowSin
                            sinValues[base + half + frequencyCount + index] = columnSin
                        }
                        patch += 1
                    }
                }
            }
        }

        return (
            MLXArray(cosValues, [count, headDim]),
            MLXArray(sinValues, [count, headDim])
        )
    }
}

nonisolated final class LFM3VLVisionLayer: Module {
    let isAttentionLayer: Bool

    @ModuleInfo(key: "operator_norm") var operatorNorm: RMSNorm
    @ModuleInfo(key: "ffn_norm") var ffnNorm: RMSNorm
    @ModuleInfo(key: "feed_forward") var feedForward: LFM3VLVisionMLP
    @ModuleInfo(key: "self_attn") var selfAttention: LFM3VLVisionAttention?
    @ModuleInfo(key: "conv") var conv: LFM3VLVisionConv?

    init(_ configuration: LFM3VLConfiguration.VisionConfiguration, layerIndex: Int) {
        self.isAttentionLayer = configuration.layerTypes[layerIndex] == "full_attention"

        self._operatorNorm.wrappedValue = RMSNorm(
            dimensions: configuration.hiddenSize, eps: configuration.normEps)
        self._ffnNorm.wrappedValue = RMSNorm(
            dimensions: configuration.hiddenSize, eps: configuration.normEps)
        self._feedForward.wrappedValue = LFM3VLVisionMLP(configuration)

        if isAttentionLayer {
            self._selfAttention.wrappedValue = LFM3VLVisionAttention(configuration)
        } else {
            self._conv.wrappedValue = LFM3VLVisionConv(configuration)
        }
    }

    func callAsFunction(
        _ input: MLXArray, cos: MLXArray, sin: MLXArray, gridHeight: Int, gridWidth: Int
    ) -> MLXArray {
        let operatorOutput: MLXArray
        if let selfAttention {
            operatorOutput = selfAttention(operatorNorm(input), cos: cos, sin: sin)
        } else {
            operatorOutput = conv!(
                operatorNorm(input), gridHeight: gridHeight, gridWidth: gridWidth)
        }

        var hidden = input + operatorOutput
        hidden += feedForward(ffnNorm(hidden))
        return hidden
    }
}

nonisolated final class LFM3VLVisionMLP: Module {
    @ModuleInfo(key: "w1") var weight1: Linear
    @ModuleInfo(key: "w2") var weight2: Linear
    @ModuleInfo(key: "w3") var weight3: Linear

    init(_ configuration: LFM3VLConfiguration.VisionConfiguration) {
        self._weight1.wrappedValue = Linear(
            configuration.hiddenSize, configuration.intermediateSize, bias: false)
        self._weight2.wrappedValue = Linear(
            configuration.intermediateSize, configuration.hiddenSize, bias: false)
        self._weight3.wrappedValue = Linear(
            configuration.hiddenSize, configuration.intermediateSize, bias: false)
    }

    func callAsFunction(_ hidden: MLXArray) -> MLXArray {
        weight2(silu(weight1(hidden)) * weight3(hidden))
    }
}

nonisolated final class LFM3VLVisionAttention: Module {
    let numHeads: Int
    let numKeyValueHeads: Int
    let headDim: Int
    let keyValueGroups: Int
    let scale: Float

    @ModuleInfo(key: "q_proj") var qProj: Linear
    @ModuleInfo(key: "k_proj") var kProj: Linear
    @ModuleInfo(key: "v_proj") var vProj: Linear
    @ModuleInfo(key: "out_proj") var outProj: Linear
    @ModuleInfo(key: "q_layernorm") var qLayernorm: RMSNorm
    @ModuleInfo(key: "k_layernorm") var kLayernorm: RMSNorm

    init(_ configuration: LFM3VLConfiguration.VisionConfiguration) {
        self.numHeads = configuration.numAttentionHeads
        self.numKeyValueHeads = configuration.numKeyValueHeads
        self.headDim = configuration.headDim
        self.keyValueGroups = configuration.numAttentionHeads / configuration.numKeyValueHeads
        self.scale = pow(Float(configuration.headDim), -0.5)

        let dimension = configuration.hiddenSize
        self._qProj.wrappedValue = Linear(
            dimension, numHeads * headDim, bias: false)
        self._kProj.wrappedValue = Linear(
            dimension, numKeyValueHeads * headDim, bias: false)
        self._vProj.wrappedValue = Linear(
            dimension, numKeyValueHeads * headDim, bias: false)
        self._outProj.wrappedValue = Linear(
            numHeads * headDim, dimension, bias: false)
        self._qLayernorm.wrappedValue = RMSNorm(
            dimensions: headDim, eps: configuration.normEps)
        self._kLayernorm.wrappedValue = RMSNorm(
            dimensions: headDim, eps: configuration.normEps)
    }

    func callAsFunction(_ hidden: MLXArray, cos: MLXArray, sin: MLXArray) -> MLXArray {
        let count = hidden.dim(0)

        var queries = qLayernorm(
            qProj(hidden).reshaped(count, numHeads, headDim))
        var keys = kLayernorm(
            kProj(hidden).reshaped(count, numKeyValueHeads, headDim))
        let values = vProj(hidden).reshaped(count, numKeyValueHeads, headDim)

        queries = Self.applyRoPE(queries, cos: cos, sin: sin)
        keys = Self.applyRoPE(keys, cos: cos, sin: sin)

        let queryHeads = queries.transposed(1, 0, 2).expandedDimensions(axis: 0)
        var keyHeads = keys.transposed(1, 0, 2).expandedDimensions(axis: 0)
        var valueHeads = values.transposed(1, 0, 2).expandedDimensions(axis: 0)

        if keyValueGroups > 1 {
            keyHeads = repeated(keyHeads, count: keyValueGroups, axis: 1)
            valueHeads = repeated(valueHeads, count: keyValueGroups, axis: 1)
        }

        let attention = MLXFast.scaledDotProductAttention(
            queries: queryHeads, keys: keyHeads, values: valueHeads,
            scale: scale, mask: .none)

        let merged = attention.transposed(0, 2, 1, 3).reshaped(count, -1)
        return outProj(merged)
    }

    private static func applyRoPE(
        _ values: MLXArray, cos: MLXArray, sin: MLXArray
    ) -> MLXArray {
        let originalType = values.dtype
        let float = values.asType(.float32)
        let cos = cos.expandedDimensions(axis: -2)
        let sin = sin.expandedDimensions(axis: -2)
        return (float * cos + rotateHalf(float) * sin).asType(originalType)
    }

    private static func rotateHalf(_ values: MLXArray) -> MLXArray {
        let half = values.dim(-1) / 2
        return concatenated(
            [-values[.ellipsis, half...], values[.ellipsis, ..<half]], axis: -1)
    }
}

nonisolated final class LFM3VLVisionConv: Module {
    let mergeSize: Int

    @ModuleInfo(key: "in_proj") var inProj: Linear
    @ModuleInfo(key: "spatial_conv") var spatialConv: Conv2d
    @ModuleInfo(key: "out_proj") var outProj: Linear

    init(_ configuration: LFM3VLConfiguration.VisionConfiguration) {
        self.mergeSize = configuration.spatialMergeSize
        let dimension = configuration.hiddenSize

        self._inProj.wrappedValue = Linear(dimension, 3 * dimension, bias: false)
        self._spatialConv.wrappedValue = Conv2d(
            inputChannels: dimension,
            outputChannels: dimension,
            kernelSize: IntOrPair(configuration.convKernelSize),
            stride: IntOrPair(1),
            padding: IntOrPair(configuration.convKernelSize / 2),
            groups: dimension,
            bias: false)
        self._outProj.wrappedValue = Linear(dimension, dimension, bias: false)
    }

    func callAsFunction(
        _ hidden: MLXArray, gridHeight: Int, gridWidth: Int
    ) -> MLXArray {
        let parts = inProj(hidden).split(parts: 3, axis: -1)
        let gated = parts[0] * parts[2]

        // Merge-block order -> raster grid -> depthwise conv -> merge-block order.
        let raster = Self.rasterized(
            gated, gridHeight: gridHeight, gridWidth: gridWidth, mergeSize: mergeSize)
        let convolved = spatialConv(raster.expandedDimensions(axis: 0))[0]
        let blocks = Self.blockified(
            convolved, gridHeight: gridHeight, gridWidth: gridWidth, mergeSize: mergeSize)

        return outProj(parts[1] * blocks)
    }

    /// Tokens arrive as `[blockRow, blockColumn, mergeRow, mergeColumn]`.
    /// The depthwise convolution needs the spatial raster instead, so the
    /// block indices are interleaved with the inner ones before the reshape.
    static func rasterized(
        _ tokens: MLXArray, gridHeight: Int, gridWidth: Int, mergeSize: Int
    ) -> MLXArray {
        let channels = tokens.dim(-1)
        let blockHeight = gridHeight / mergeSize
        let blockWidth = gridWidth / mergeSize
        return tokens
            .reshaped(blockHeight, blockWidth, mergeSize, mergeSize, channels)
            .transposed(0, 2, 1, 3, 4)
            .reshaped(gridHeight, gridWidth, channels)
    }

    /// Inverse of ``rasterized(_:gridHeight:gridWidth:mergeSize:)``.
    static func blockified(
        _ raster: MLXArray, gridHeight: Int, gridWidth: Int, mergeSize: Int
    ) -> MLXArray {
        let channels = raster.dim(-1)
        let blockHeight = gridHeight / mergeSize
        let blockWidth = gridWidth / mergeSize
        return raster
            .reshaped(blockHeight, mergeSize, blockWidth, mergeSize, channels)
            .transposed(0, 2, 1, 3, 4)
            .reshaped(gridHeight * gridWidth, channels)
    }
}

/// Merges each `downsampleFactor ** 2` vision tokens into one language token.
nonisolated final class LFM3VLProjector: Module {
    let downsampleFactor: Int

    @ModuleInfo(key: "layer_norm") var layerNorm: LayerNorm
    @ModuleInfo(key: "linear_1") var linear1: Linear
    @ModuleInfo(key: "linear_2") var linear2: Linear

    init(_ configuration: LFM3VLConfiguration) {
        self.downsampleFactor = configuration.downsampleFactor
        let visionDimension = configuration.visionConfig.hiddenSize
        let mergedDimension =
            visionDimension * configuration.downsampleFactor * configuration.downsampleFactor

        self._layerNorm.wrappedValue = LayerNorm(
            dimensions: visionDimension, eps: configuration.projectorLayerNormEps)
        self._linear1.wrappedValue = Linear(
            mergedDimension, configuration.projectorHiddenSize,
            bias: configuration.projectorBias)
        self._linear2.wrappedValue = Linear(
            configuration.projectorHiddenSize, configuration.textConfig.hiddenSize,
            bias: configuration.projectorBias)
    }

    func callAsFunction(_ features: MLXArray) -> MLXArray {
        let merge = downsampleFactor * downsampleFactor
        let count = features.dim(0)
        var hidden = layerNorm(features)
        hidden = hidden.reshaped(count / merge, -1)
        return linear2(gelu(linear1(hidden)))
    }
}
