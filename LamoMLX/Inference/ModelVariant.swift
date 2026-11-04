import Foundation

/// One downloadable checkpoint. All variants share the same architecture,
/// tokenizer and generation settings; only the weight precision differs.
nonisolated struct ModelVariant: Identifiable, Hashable, Sendable {
    let id: String
    let bits: Int
    let title: String
    let approximateSize: String
    let weightsBytes: Int
    /// Whether this checkpoint includes the vision tower and accepts images.
    let supportsImages: Bool

    init(
        id: String,
        bits: Int,
        title: String,
        approximateSize: String,
        weightsBytes: Int,
        supportsImages: Bool = false
    ) {
        self.id = id
        self.bits = bits
        self.title = title
        self.approximateSize = approximateSize
        self.weightsBytes = weightsBytes
        self.supportsImages = supportsImages
    }
}

nonisolated extension ModelVariant {
    static let fourBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-4bit",
        bits: 4,
        title: "1.7B · 4-bit MLX",
        approximateSize: "≈ 1 ГБ",
        weightsBytes: 973_083_386
    )

    static let optiQ4Bit = ModelVariant(
        id: "mlx-community/LFM3-1.7B-OptiQ-4bit",
        bits: 4,
        title: "1.7B · OptiQ 4-bit",
        approximateSize: "≈ 1,36 ГБ",
        weightsBytes: 1_341_304_990
    )

    static let fiveBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-5bit",
        bits: 5,
        title: "1.7B · 5-bit MLX",
        approximateSize: "≈ 1,19 ГБ",
        weightsBytes: 1_189_135_385
    )

    static let sixBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-6bit",
        bits: 6,
        title: "1.7B · 6-bit MLX",
        approximateSize: "≈ 1,41 ГБ",
        weightsBytes: 1_405_187_179
    )

    static let eightBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-8bit",
        bits: 8,
        title: "1.7B · 8-bit MLX",
        approximateSize: "≈ 1,84 ГБ",
        weightsBytes: 1_837_290_805
    )

    static let visionOptiQ4Bit = ModelVariant(
        id: "mlx-community/LFM3-VL-2B-OptiQ-4bit",
        bits: 4,
        title: "VL 2B · OptiQ 4-bit",
        approximateSize: "≈ 1,7 ГБ",
        weightsBytes: 1_707_066_432,
        supportsImages: true
    )
}

/// Model metadata shared by the engine and the UI.
nonisolated enum ModelCatalog {
    static let variants: [ModelVariant] = [
        .fourBit, .optiQ4Bit, .fiveBit, .sixBit, .eightBit, .visionOptiQ4Bit,
    ]
    static let defaultVariant = ModelVariant.fourBit
    /// Default KV-cache capacity. Text checkpoints support 256K positions and
    /// LFM3-VL supports 128K; users can raise this in Settings on devices with
    /// enough memory.
    static let defaultContextTokens = 8192
    static let systemPrompt =
        "Ты — полезный ассистент. Отвечай на языке пользователя, по умолчанию по-русски. Отвечай кратко и по делу."
}

/// Geometry of the checkpoint, used for KV-cache estimates.
nonisolated enum ModelGeometry {
    static let layerCount = 24

    /// 6 full-attention layers plus 5 sliding-window layers.
    static let fullAttentionLayers = 6
    static let slidingAttentionLayers = 5
    static let slidingWindow = 256
    static let kvHeads = 4
    static let headDim = 128

    static var kvBytesPerTokenPerLayer: Int {
        2 * kvHeads * headDim * 2
    }

    /// Cache added by a token while the sliding window is still filling.
    static var kvBytesPerToken: Int {
        kvBytesPerTokenPerLayer * (fullAttentionLayers + slidingAttentionLayers)
    }

    static func kvCacheBytes(contextTokens: Int) -> Int {
        let tokens = max(0, contextTokens)
        let slidingTokens = min(tokens, slidingWindow)
        return (fullAttentionLayers * tokens + slidingAttentionLayers * slidingTokens)
            * kvBytesPerTokenPerLayer
    }
}
