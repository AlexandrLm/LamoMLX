import Foundation

/// One downloadable checkpoint. Text and vision models share the LFM3
/// architecture; a variant only chooses precision and repository.
nonisolated struct ModelVariant: Identifiable, Hashable, Sendable {
    let id: String
    /// Stable identifier of the base model this checkpoint belongs to.
    let familyID: String
    let bits: Int
    /// Full label used in navigation and benchmark results.
    let title: String
    /// Short precision label used inside the model card.
    let shortTitle: String
    let note: String
    let approximateSize: String
    let weightsBytes: Int
    let supportsImages: Bool
    let isRecommended: Bool
    let isOptiQ: Bool
    /// Files the checkpoint needs beyond the shared LFM3 set.
    let extraRequiredFiles: [String]

    init(
        id: String,
        familyID: String,
        bits: Int,
        title: String,
        shortTitle: String,
        note: String,
        approximateSize: String,
        weightsBytes: Int,
        supportsImages: Bool = false,
        isRecommended: Bool = false,
        isOptiQ: Bool = false,
        extraRequiredFiles: [String] = []
    ) {
        self.id = id
        self.familyID = familyID
        self.bits = bits
        self.title = title
        self.shortTitle = shortTitle
        self.note = note
        self.approximateSize = approximateSize
        self.weightsBytes = weightsBytes
        self.supportsImages = supportsImages
        self.isRecommended = isRecommended
        self.isOptiQ = isOptiQ
        self.extraRequiredFiles = extraRequiredFiles
    }

    /// BF16 and the larger 8-bit vision checkpoint are a poor fit for phones.
    var isHeavy: Bool { weightsBytes >= 2_000_000_000 }

    var hfURL: URL {
        URL(string: "https://huggingface.co/\(id)") ?? URL(string: "https://huggingface.co")!
    }
}

/// One row of the Hugging Face model-details table shown on the card.
nonisolated struct ModelFact: Hashable, Sendable, Identifiable {
    let label: String
    let value: String

    var id: String { label }
}

/// A base model from Hugging Face plus the MLX checkpoints the app can run.
/// Text and facts mirror the model card on Hugging Face.
///
/// Adding a family needs no artwork: the UI identifies it by the publisher's
/// Hugging Face avatar, and the publisher comes from `hfURL` unless given.
nonisolated struct ModelFamily: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    /// Hugging Face organization or user that created the base model. Drives
    /// the avatar in the library, so it names the model's creator, not a
    /// re-host such as `mlx-community` that may serve the checkpoints.
    let author: String
    let tagline: String
    let summary: String
    let highlights: [String]
    let caveat: String?
    let facts: [ModelFact]
    let parameters: String
    let context: String
    let capability: String
    /// The base model card: `https://huggingface.co/<author>/<model>`.
    let hfURL: URL
    let variants: [ModelVariant]

    init(
        id: String,
        title: String,
        author: String? = nil,
        tagline: String,
        summary: String,
        highlights: [String],
        caveat: String?,
        facts: [ModelFact],
        parameters: String,
        context: String,
        capability: String,
        hfURL: URL,
        variants: [ModelVariant]
    ) {
        self.id = id
        self.title = title
        self.author = author ?? Self.owner(of: hfURL) ?? ""
        self.tagline = tagline
        self.summary = summary
        self.highlights = highlights
        self.caveat = caveat
        self.facts = facts
        self.parameters = parameters
        self.context = context
        self.capability = capability
        self.hfURL = hfURL
        self.variants = variants
    }

    var supportsImages: Bool { variants.contains(where: \.supportsImages) }

    /// First path component of a Hugging Face model URL: the repo owner.
    static func owner(of url: URL) -> String? {
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count >= 2, let owner = components.first, !owner.isEmpty else {
            return nil
        }
        return owner
    }
}

nonisolated extension ModelFamily {
    static let textID = "lfm3-1.7b"
    static let visionID = "lfm3-vl-2b"
}

nonisolated extension ModelVariant {
    // MARK: LFM3-1.7B

    static let fourBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-4bit",
        familyID: ModelFamily.textID,
        bits: 4,
        title: "LFM3-1.7B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        approximateSize: String(localized: "≈ 1,0 ГБ"),
        weightsBytes: 973_083_386,
        isRecommended: true
    )

    static let optiQ4Bit = ModelVariant(
        id: "mlx-community/LFM3-1.7B-OptiQ-4bit",
        familyID: ModelFamily.textID,
        bits: 4,
        title: "LFM3-1.7B · OptiQ 4-bit",
        shortTitle: "OptiQ 4-bit",
        note: String(localized: "Смешанная точность"),
        approximateSize: String(localized: "≈ 1,4 ГБ"),
        weightsBytes: 1_341_304_990,
        isOptiQ: true
    )

    static let fiveBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-5bit",
        familyID: ModelFamily.textID,
        bits: 5,
        title: "LFM3-1.7B · 5-bit",
        shortTitle: "5-bit",
        note: String(localized: "Точнее 4-bit"),
        approximateSize: String(localized: "≈ 1,2 ГБ"),
        weightsBytes: 1_189_135_385
    )

    static let sixBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-6bit",
        familyID: ModelFamily.textID,
        bits: 6,
        title: "LFM3-1.7B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        approximateSize: String(localized: "≈ 1,4 ГБ"),
        weightsBytes: 1_405_187_179
    )

    static let eightBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-8bit",
        familyID: ModelFamily.textID,
        bits: 8,
        title: "LFM3-1.7B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        approximateSize: String(localized: "≈ 1,8 ГБ"),
        weightsBytes: 1_837_290_805
    )

    static let textBF16 = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-bf16",
        familyID: ModelFamily.textID,
        bits: 16,
        title: "LFM3-1.7B · BF16",
        shortTitle: "BF16",
        note: String(localized: "Референс, много памяти"),
        approximateSize: String(localized: "≈ 3,5 ГБ"),
        weightsBytes: 3_457_639_585
    )

    // MARK: LFM3-VL-2B

    static let visionOptiQ4Bit = ModelVariant(
        id: "mlx-community/LFM3-VL-2B-OptiQ-4bit",
        familyID: ModelFamily.visionID,
        bits: 4,
        title: "LFM3-VL-2B · OptiQ 4-bit",
        shortTitle: "OptiQ 4-bit",
        note: String(localized: "Смешанная точность"),
        approximateSize: String(localized: "≈ 1,7 ГБ"),
        weightsBytes: 1_689_158_174,
        supportsImages: true,
        isRecommended: true,
        isOptiQ: true,
        extraRequiredFiles: ["processor_config.json", "optiq_vision.safetensors"]
    )

    static let visionFourBit = ModelVariant(
        id: "LiquidAI/LFM3-VL-2B-MLX-4bit",
        familyID: ModelFamily.visionID,
        bits: 4,
        title: "LFM3-VL-2B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Компактный вариант"),
        approximateSize: String(localized: "≈ 1,6 ГБ"),
        weightsBytes: 1_590_959_088,
        supportsImages: true,
        extraRequiredFiles: ["processor_config.json"]
    )

    static let visionFiveBit = ModelVariant(
        id: "LiquidAI/LFM3-VL-2B-MLX-5bit",
        familyID: ModelFamily.visionID,
        bits: 5,
        title: "LFM3-VL-2B · 5-bit",
        shortTitle: "5-bit",
        note: String(localized: "Точнее 4-bit"),
        approximateSize: String(localized: "≈ 1,6 ГБ"),
        weightsBytes: 1_567_912_704,
        supportsImages: true,
        extraRequiredFiles: ["processor_config.json"]
    )

    static let visionSixBit = ModelVariant(
        id: "LiquidAI/LFM3-VL-2B-MLX-6bit",
        familyID: ModelFamily.visionID,
        bits: 6,
        title: "LFM3-VL-2B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        approximateSize: String(localized: "≈ 1,8 ГБ"),
        weightsBytes: 1_783_964_482,
        supportsImages: true,
        extraRequiredFiles: ["processor_config.json"]
    )

    static let visionEightBit = ModelVariant(
        id: "LiquidAI/LFM3-VL-2B-MLX-8bit",
        familyID: ModelFamily.visionID,
        bits: 8,
        title: "LFM3-VL-2B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        approximateSize: String(localized: "≈ 2,2 ГБ"),
        weightsBytes: 2_216_068_156,
        supportsImages: true,
        extraRequiredFiles: ["processor_config.json"]
    )

    static let visionBF16 = ModelVariant(
        id: "LiquidAI/LFM3-VL-2B-MLX-bf16",
        familyID: ModelFamily.visionID,
        bits: 16,
        title: "LFM3-VL-2B · BF16",
        shortTitle: "BF16",
        note: String(localized: "Референс, много памяти"),
        approximateSize: String(localized: "≈ 3,8 ГБ"),
        weightsBytes: 3_836_416_886,
        supportsImages: true,
        extraRequiredFiles: ["processor_config.json"]
    )
}

/// Model metadata shared by the engine and the UI.
nonisolated enum ModelCatalog {
    static let families: [ModelFamily] = [
        ModelFamily(
            id: ModelFamily.textID,
            title: "LFM3-1.7B",
            tagline: String(localized: "Текстовая модель для локальных агентов"),
            summary: String(localized: "Текстовая модель для локальных агентов и специализированных приложений на три-гибридной архитектуре: 13 свёрточных слоёв, 5 скользящих и 6 глобальных attention. Посттренинг под агентские сценарии и вызов инструментов, контекст 256K. В 4-bit занимает около 1 ГБ."),
            highlights: [
                String(localized: "Агентский посттренинг для Hermes Agent, Pi и OpenClaw: вызов инструментов и структурированный вывод."),
                String(localized: "16 языков, включая русский; словарь на 128 000 токенов."),
                String(localized: "Специализация под домен, формат и инструменты через fine-tuning на одной GPU."),
            ],
            caveat: String(localized: "Не рекомендуется для агентского кодинга и сложных многошаговых рассуждений."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "1,73B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "24 слоя: 13 conv, 5 sliding, 6 global")),
                ModelFact(label: String(localized: "Языки"), value: String(localized: "16, включая русский")),
                ModelFact(label: String(localized: "Лицензия"), value: "LFM Open License v1.0"),
            ],
            parameters: "1,73B",
            context: "256K",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/LiquidAI/LFM3-1.7B")!,
            variants: [
                .fourBit, .optiQ4Bit, .fiveBit, .sixBit, .eightBit, .textBF16
            ]
        ),
        ModelFamily(
            id: ModelFamily.visionID,
            title: "LFM3-VL-2B",
            tagline: String(localized: "Понимает изображения, документы и видео"),
            summary: String(localized: "Модель для локального понимания изображений и видео: принимает текст, изображения и видео на нативном разрешении. Языковая часть — LFM3, рядом собственный vision-энкодер на 164M параметров и проектор на 25M. Каждый блок 2×2 патча становится одним токеном."),
            highlights: [
                String(localized: "Видео: первый LFM с видео на входе — лекции, съёмка с телефона, кадры с камеры."),
                String(localized: "Thinking: рассуждает по шагам перед ответом, помогает со схемами, графиками и математикой."),
                String(localized: "Пространственное мышление: находит объекты и оценивает их расположение — основа для роботов."),
            ],
            caveat: String(localized: "Не рекомендуется для кодинга, многоходовых диалогов и сложных рассуждений."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: String(localized: "1,92B: 1,73B LM + 164M vision + 25M проектор")),
                ModelFact(label: "Vision", value: String(localized: "14 слоёв, патчи 16×16, 2D RoPE")),
                ModelFact(label: String(localized: "Вход"), value: String(localized: "Текст, изображения, видео")),
                ModelFact(label: String(localized: "Лицензия"), value: "LFM Open License v1.0"),
            ],
            parameters: "1,92B",
            context: "128K",
            capability: String(localized: "Изображения"),
            hfURL: URL(string: "https://huggingface.co/LiquidAI/LFM3-VL-2B")!,
            variants: [
                .visionOptiQ4Bit, .visionFourBit, .visionFiveBit,
                .visionSixBit, .visionEightBit, .visionBF16
            ]
        )
    ]

    static let variants: [ModelVariant] = families.flatMap(\.variants)
    static let defaultVariant = ModelVariant.fourBit
    /// Default KV-cache capacity. Text checkpoints support 256K positions and
    /// LFM3-VL supports 128K; users can raise this in Settings on devices with
    /// enough memory.
    static let defaultContextTokens = 8192
    static let systemPrompt = String(
        localized: "Ты — полезный ассистент. Отвечай на языке пользователя, по умолчанию по-русски. Отвечай кратко и по делу.")

    static func family(for variant: ModelVariant) -> ModelFamily? {
        families.first { $0.id == variant.familyID }
    }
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

    static func kvCacheBytes(contextTokens: Int) -> Int {
        let tokens = max(0, contextTokens)
        let slidingTokens = min(tokens, slidingWindow)
        return (fullAttentionLayers * tokens + slidingAttentionLayers * slidingTokens)
            * kvBytesPerTokenPerLayer
    }
}
