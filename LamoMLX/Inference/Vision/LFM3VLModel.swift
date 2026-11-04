import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM
import MLXNN

/// LFM3-VL: the LFM3 text backbone plus an LFM3-VL vision tower and projector.
///
/// The module tree mirrors the checkpoint names (`vision_tower.*`,
/// `multi_modal_projector.*`, `language_model.*`), so the weights load without
/// renaming. Text generation reuses the text-only `LFM3Model`, which keeps the
/// architecture and sampling behavior identical between the text and vision
/// checkpoints.
nonisolated final class LFM3VLModel: Module, VLMModel, KVCacheDimensionProvider,
    AdditionalWeightFilesProviding, PreparedInputSplitting
{
    let configuration: LFM3VLConfiguration

    @ModuleInfo(key: "vision_tower") var visionTower: LFM3VLVisionTower
    @ModuleInfo(key: "multi_modal_projector") var multiModalProjector: LFM3VLProjector
    @ModuleInfo(key: "language_model") var languageModel: LFM3Model

    var kvHeads: [Int] { languageModel.kvHeads }
    var loraLayers: [Module] { languageModel.loraLayers }
    var toolCallFormat: ToolCallFormat? { languageModel.toolCallFormat }
    var reasoningConfig: ReasoningConfig? { languageModel.reasoningConfig }

    /// OptiQ keeps the bf16 vision tower next to the quantized text model. The
    /// index usually names it; the explicit fallback covers checkpoints whose
    /// index is missing or incomplete.
    var additionalWeightFiles: [String] { ["optiq_vision.safetensors"] }

    init(_ configuration: LFM3VLConfiguration) {
        self.configuration = configuration

        self._visionTower.wrappedValue = LFM3VLVisionTower(configuration.visionConfig)
        self._multiModalProjector.wrappedValue = LFM3VLProjector(configuration)
        self._languageModel.wrappedValue = LFM3Model(configuration.textConfig)
    }

    // MARK: - Checkpoint

    func prepareCheckpoint(_ checkpoint: ModelCheckpoint) throws -> ModelCheckpoint {
        var checkpoint = checkpoint
        var weights = checkpoint.weights

        if configuration.textConfig.tieWordEmbeddings {
            weights = weights.filter { name, _ in
                !name.split(separator: ".").contains("lm_head")
            }
        }

        // PyTorch stores the depthwise short conv as [channels, 1, kernel];
        // MLX expects [channels, kernel, 1]. Already-converted MLX checkpoints
        // carry the target layout and are left untouched.
        for (name, value) in weights where name.hasSuffix("conv.conv.weight") {
            guard value.ndim == 3 else { continue }
            if value.dim(-1) > value.dim(1) {
                weights[name] = value.transposed(0, 2, 1)
            }
        }

        checkpoint.weights = weights
        return checkpoint
    }

    // MARK: - Inference

    func prepare(
        _ input: LMInput, cache: [KVCache], state: LMOutput.State?,
        prefill: PrefillParameters
    ) throws -> PrepareResult {
        let embeddings = try inputEmbeddings(input)
        let total = embeddings.dim(1)
        guard total > 0 else {
            throw VLMError.processing("The prepared prompt is empty")
        }

        var logits: MLXArray?
        try withPreparedCache(cache, lengths: input.text.sequenceLengths) {
            let processed = try prefill.forEachChunk(total: total) { range in
                _ = languageModel.model(
                    embeddings: embeddings[0..., range, 0...], cache: cache)
                asyncEval(cache)
            }
            if processed > 0 {
                eval(cache)
            }

            let tail = embeddings[0..., processed..., 0...]
            let hidden = languageModel.model(embeddings: tail, cache: cache)
            let last = hidden[0..., (hidden.dim(1) - 1)..., 0...]
            logits = languageModel.projectLogits(last)
            prefill.progress?(total, total)
        }

        guard let logits else {
            throw VLMError.processing("The model produced no logits")
        }
        return .logits(LMOutput(logits: logits))
    }

    func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
        languageModel(inputs, cache: cache)
    }

    /// The hybrid cache plan (conv state for 13 layers, rotating / full KV for
    /// the attention layers) lives in the text model.
    func newCache(parameters: GenerateParameters?) throws -> [KVCache] {
        try languageModel.newCache(parameters: parameters)
    }

    private func inputEmbeddings(_ input: LMInput) throws -> MLXArray {
        var tokens = input.text.tokens
        if tokens.ndim == 1 {
            tokens = tokens.expandedDimensions(axis: 0)
        }
        guard tokens.ndim == 2, tokens.dim(0) == 1 else {
            throw VLMError.processing("LFM3-VL expects a single prompt sequence")
        }

        var embeddings = languageModel.model.embed(tokens)
        if embeddings.ndim == 2 {
            embeddings = embeddings.expandedDimensions(axis: 0)
        }

        guard let image = input.image, let frames = image.frames, !frames.isEmpty else {
            return embeddings
        }

        let pixelType = visionTower.patchifier.weight.dtype
        let features = try visionTower.features(
            pixels: image.pixels.asType(pixelType),
            frames: frames,
            projector: multiModalProjector
        ).asType(embeddings.dtype)

        let tokensArray = tokens.flattened().asArray(Int.self)
        let positions = tokensArray.enumerated().compactMap { offset, token in
            token == configuration.imageTokenId ? offset : nil
        }
        guard positions.count == features.dim(0) else {
            throw VLMError.processing(
                "Image features and image tokens do not match: tokens \(positions.count), "
                    + "features \(features.dim(0))")
        }

        embeddings[0..., MLXArray(positions), 0...] =
            features.expandedDimensions(axis: 0)
        return embeddings
    }

    // MARK: - Cache reuse

    /// Carves the suffix of a prepared prompt that starts at `prefixTokenCount`.
    ///
    /// The processor lays images out as whole blocks in frame order, so a cut
    /// is safe exactly when it falls between blocks or before the first one.
    /// Cached images are dropped from the payload; the vision tower then
    /// encodes only the new images instead of the whole history.
    func splitPreparedInput(_ input: LMInput, droppingFirst prefixTokenCount: Int) -> LMInput? {
        guard input.audio == nil, input.video == nil else { return nil }

        let tokens = input.text.tokens
        guard tokens.ndim == 2, tokens.dim(0) == 1 else { return nil }
        let ids = tokens.asArray(Int.self)

        // The processor emits no mask; an all-ones one is equivalent, but any
        // other mask is padding this routine will not reinterpret.
        if let mask = input.text.mask {
            guard mask.size == ids.count,
                mask.asType(.int32).asArray(Int32.self).allSatisfy({ $0 == 1 })
            else { return nil }
        }

        guard let image = input.image, image.positionIds == nil,
            let frames = image.frames,
            let plan = Self.imageSplitPlan(
                tokenIds: ids, frames: frames, droppingFirst: prefixTokenCount,
                imageTokenId: configuration.imageTokenId,
                mergeSize: configuration.downsampleFactor)
        else { return nil }

        let totalRows = frames.reduce(0) { $0 + $1.product }
        guard image.pixels.ndim == 2, image.pixels.dim(0) == totalRows else { return nil }

        let remainingPixels = image.pixels[plan.rowOffset ..< totalRows, 0...]
        let suffix = MLXArray(Array(ids[prefixTokenCount...])).expandedDimensions(axis: 0)
        return LMInput(
            text: .init(tokens: suffix),
            image: LMInput.ProcessedImage(pixels: remainingPixels, frames: plan.frames))
    }

    /// Describes which whole image blocks a cache boundary covers.
    ///
    /// Returns `nil` when the boundary lands inside a media block, when the
    /// payload cannot be attributed frame by frame, or when the suffix would
    /// carry no images at all.
    static func imageSplitPlan(
        tokenIds: [Int],
        frames: [THW],
        droppingFirst prefixTokenCount: Int,
        imageTokenId: Int,
        mergeSize: Int
    ) -> LFM3VLImageSplitPlan? {
        guard prefixTokenCount > 0, prefixTokenCount < tokenIds.count else { return nil }
        let mergeLength = mergeSize * mergeSize
        guard mergeLength > 0, !frames.isEmpty else { return nil }

        let totalImageTokens = tokenIds.count { $0 == imageTokenId }
        var tokensPerFrame: [Int] = []
        var rowsPerFrame: [Int] = []
        tokensPerFrame.reserveCapacity(frames.count)
        rowsPerFrame.reserveCapacity(frames.count)
        for frame in frames {
            guard frame.t == 1, frame.product > 0, frame.product % mergeLength == 0 else {
                return nil
            }
            tokensPerFrame.append(frame.product / mergeLength)
            rowsPerFrame.append(frame.product)
        }
        guard tokensPerFrame.reduce(0, +) == totalImageTokens else { return nil }

        let prefixImageTokens = tokenIds[..<prefixTokenCount].count { $0 == imageTokenId }
        var consumedTokens = 0
        var consumedRows = 0
        var dropped = 0
        while dropped < frames.count, consumedTokens < prefixImageTokens {
            consumedTokens += tokensPerFrame[dropped]
            consumedRows += rowsPerFrame[dropped]
            dropped += 1
        }
        // Overshooting means the boundary fell inside a media block.
        guard consumedTokens == prefixImageTokens, dropped < frames.count else { return nil }
        return LFM3VLImageSplitPlan(
            rowOffset: consumedRows, frames: Array(frames[dropped...]))
    }
}

/// The image side of a cache boundary the model proved safe to split.
nonisolated struct LFM3VLImageSplitPlan: Sendable {
    /// Number of leading pixel rows the cached prefix already covers.
    let rowOffset: Int
    /// Frames that remain in the suffix.
    let frames: [THW]
}
