import Foundation

/// One downloadable checkpoint. Text and vision models share the LFM3
/// architecture; a variant only chooses precision and repository.
nonisolated struct ModelVariant: Identifiable, Hashable, Sendable {
    let id: String
    /// Stable identifier of the base model this checkpoint belongs to.
    let familyID: String
    let bits: Int
    /// Full label used in navigation and model cards.
    let title: String
    /// Short precision label used inside the model card.
    let shortTitle: String
    let note: String
    let approximateSize: String
    let weightsBytes: Int
    let supportsImages: Bool
    let isRecommended: Bool
    let isOptiQ: Bool
    /// Pinned Hugging Face commit: a repository that changes after a release
    /// must not change the app, and Python measures the same weights.
    let revision: String?
    /// Files the checkpoint needs beyond the shared required set.
    let extraRequiredFiles: [String]
    /// Architecture geometry used for the KV-cache estimate in settings and metrics.
    let geometry: ModelGeometry
    /// Largest context window the checkpoint was trained for.
    let maxContextTokens: Int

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
        revision: String? = nil,
        extraRequiredFiles: [String] = [],
        geometry: ModelGeometry = .lfm3,
        maxContextTokens: Int = 262_144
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
        self.revision = revision
        self.extraRequiredFiles = extraRequiredFiles
        self.geometry = geometry
        self.maxContextTokens = maxContextTokens
    }

    /// Checkpoints whose model cards declare English and Chinese only. They
    /// answer Russian prompts acceptably, but a Russian system instruction
    /// derails reasoning in the small quantized variants.
    var prefersEnglishInstructions: Bool {
        switch familyID {
        case ModelFamily.miniCPM5OneBID, ModelFamily.miniCPM5TwoBID,
            ModelFamily.sparkFourBID, ModelFamily.sparkOnePointSevenBID,
            ModelFamily.nanbeigeThreeBID:
            return true
        default:
            return false
        }
    }

    /// Extra chat-template arguments. MiniCPM5, Qwen3.5 and Spark only open a
    /// reasoning channel when the template receives `enable_thinking`; without
    /// it their templates either skip thinking or answer without a prefill.
    var chatTemplateContext: [String: any Sendable]? {
        switch familyID {
        case ModelFamily.qwen35FourBID, ModelFamily.qwen35TwoBID,
            ModelFamily.miniCPM5OneBID, ModelFamily.miniCPM5TwoBID,
            ModelFamily.sparkFourBID, ModelFamily.sparkOnePointSevenBID,
            ModelFamily.nanbeigeThreeBID:
            return ["enable_thinking": true]
        default:
            return nil
        }
    }

    /// Template arguments for a chat turn with reasoning on or off. Every
    /// catalog template reads `enable_thinking`; LFM3 defaults it to true,
    /// so turning it off must always be explicit.
    func chatTemplateContext(thinking: Bool) -> [String: any Sendable]? {
        guard !thinking else { return chatTemplateContext }
        var context = chatTemplateContext ?? [:]
        context["enable_thinking"] = false
        return context
    }

    /// Context presets that fit the checkpoint's trained window.
    var contextOptions: [Int] {
        let options = GenerationSettings.contextOptions.filter { $0 <= maxContextTokens }
        return options.isEmpty ? [ModelCatalog.defaultContextTokens] : options
    }

    /// Sampling values from the model card / generation_config.json. Model
    /// families differ a lot: LFM3 expects almost greedy decoding, while
    /// Qwen3.5, Spark and Nanbeige expect high temperature.
    var recommendedSampling: ModelSamplingPreset {
        switch familyID {
        case ModelFamily.textID, ModelFamily.visionID:
            return ModelSamplingPreset(
                temperature: 0.1, topP: 1.0, topK: 50, repetitionPenalty: 1.1)
        case ModelFamily.qwen35FourBID:
            return ModelSamplingPreset(
                temperature: 1.0, topP: 0.95, topK: 20, repetitionPenalty: 1.0)
        case ModelFamily.qwen35TwoBID:
            // The card warns that 2B loops at the 1.0 thinking preset; its
            // VL/precise thinking preset at 0.6 is the stable equivalent.
            return ModelSamplingPreset(
                temperature: 0.6, topP: 0.95, topK: 20, repetitionPenalty: 1.0)
        case ModelFamily.miniCPM5OneBID:
            return ModelSamplingPreset(
                temperature: 0.9, topP: 0.95, topK: 0, repetitionPenalty: 1.0)
        case ModelFamily.miniCPM5TwoBID:
            return ModelSamplingPreset(
                temperature: 1.0, topP: 0.95, topK: 0, repetitionPenalty: 1.0)
        case ModelFamily.sparkFourBID, ModelFamily.sparkOnePointSevenBID:
            return ModelSamplingPreset(
                temperature: 1.0, topP: 0.95, topK: 0, repetitionPenalty: 1.0)
        case ModelFamily.nanbeigeThreeBID:
            return ModelSamplingPreset(
                temperature: 0.6, topP: 0.95, topK: 20, repetitionPenalty: 1.0)
        default:
            let fallback = GenerationSettings.defaults
            return ModelSamplingPreset(
                temperature: fallback.temperature, topP: fallback.topP,
                topK: fallback.topK, repetitionPenalty: fallback.repetitionPenalty)
        }
    }

    /// Short explanation shown beside the recommendation on the settings
    /// screen, so a user can see why the defaults differ between models.
    var samplingRecommendationNote: String {
        switch familyID {
        case ModelFamily.textID, ModelFamily.visionID:
            return String(
                localized: "Общий чат, вызов инструментов и агенты — рекомендация из карточки LFM3.")
        case ModelFamily.qwen35FourBID:
            return String(
                localized:
                    "Режим рассуждений для общих задач — рекомендация из карточки Qwen3.5-4B.")
        case ModelFamily.qwen35TwoBID:
            return String(
                localized:
                    "Режим рассуждений с пониженной температурой: 2B реже зацикливается — рекомендация из карточки Qwen3.5-2B.")
        case ModelFamily.miniCPM5OneBID:
            return String(
                localized: "Режим размышлений — рекомендация из карточки MiniCPM5-1B.")
        case ModelFamily.miniCPM5TwoBID:
            return String(
                localized:
                    "Рекомендация из карточки MiniCPM5-2B; при повторах карточка советует штраф 1,05.")
        case ModelFamily.sparkFourBID, ModelFamily.sparkOnePointSevenBID:
            return String(
                localized:
                    "Рекомендация из карточки Spark-X2.6: top-k не ограничивает выбор.")
        case ModelFamily.nanbeigeThreeBID:
            return String(
                localized:
                    "Диалог и рассуждения — рекомендация из карточки Nanbeige4.3-3B; для агентских задач карточка советует T 1.0.")
        default:
            return String(localized: "Значения из карточки модели.")
        }
    }

    /// Drops context presets the checkpoint cannot use or the device cannot
    /// fit together with the weights. When even the weights exceed the budget,
    /// this falls back to the trained window so the caller still gets a valid
    /// preset.
    func clampedContextTokens(
        _ tokens: Int,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> Int {
        let options = contextOptions
        let safe = options.filter {
            fitsInMemory(contextTokens: $0, physicalMemory: physicalMemory)
        }
        let pool = safe.isEmpty ? options : safe
        if pool.contains(tokens) { return tokens }
        return pool.last { $0 <= tokens } ?? pool.first ?? ModelCatalog.defaultContextTokens
    }

    /// Fits a generation draft to this checkpoint's context window and to the
    /// device memory budget, then keeps the answer below the prompt reserve.
    func clampedSettings(
        _ settings: GenerationSettings,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> GenerationSettings {
        var copy = settings
        copy.contextTokens = clampedContextTokens(
            settings.contextTokens, physicalMemory: physicalMemory)
        copy.maxTokens = min(
            max(copy.maxTokens, 128),
            GenerationSettings.maxOutputTokens(for: copy.contextTokens)
        )
        return copy
    }

    /// Fits the checkpoint window and keeps the untouched default system
    /// prompt in the language the model follows best. A prompt the user wrote
    /// themselves is never replaced.
    ///
    /// Sampling switches to this checkpoint's recommendation only while the
    /// settings still hold a legacy default or another model's untouched
    /// recommendation; explicit user edits survive a model switch.
    func adaptedSettings(
        _ settings: GenerationSettings,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> GenerationSettings {
        var copy = clampedSettings(settings, physicalMemory: physicalMemory)
        if copy.matchesSampling(GenerationSettings.defaults)
            || ModelCatalog.recommendedSamplings.contains(where: {
                copy.matchesSampling($0)
            })
        {
            copy.applySampling(recommendedSampling)
        }
        if ModelCatalog.isDefaultSystemPrompt(copy.systemPrompt) {
            copy.systemPrompt = ModelCatalog.defaultSystemPrompt(for: self)
        }
        return copy
    }

    /// True when the weights and the KV cache for this context fit the safe
    /// share of physical memory.
    func fitsInMemory(
        contextTokens: Int,
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> Bool {
        GenerationMemoryBudget.fits(
            weightsBytes: weightsBytes,
            geometry: geometry,
            contextTokens: contextTokens,
            physicalMemory: physicalMemory
        )
    }

    func estimatedMemoryBytes(contextTokens: Int) -> Int {
        GenerationMemoryBudget.usedBytes(
            weightsBytes: weightsBytes,
            geometry: geometry,
            contextTokens: contextTokens
        )
    }

    /// Largest context preset that leaves the device enough memory for the
    /// system and MLX working buffers.
    func maxSafeContextTokens(
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> Int {
        let options = contextOptions
        if let safe = options.last(where: {
            fitsInMemory(contextTokens: $0, physicalMemory: physicalMemory)
        }) {
            return safe
        }
        return options.first ?? ModelCatalog.defaultContextTokens
    }

    /// Recommended context capacity: keep the app default (8K) while it fits,
    /// otherwise step down to the largest safe preset.
    func defaultContextTokens(
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> Int {
        let preferred = ModelCatalog.defaultContextTokens
        if fitsInMemory(contextTokens: preferred, physicalMemory: physicalMemory) {
            return preferred
        }
        return min(preferred, maxSafeContextTokens(physicalMemory: physicalMemory))
    }

    /// Recommended numeric settings for this checkpoint on this device.
    func recommendedSettings(
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> GenerationSettings {
        let context = defaultContextTokens(physicalMemory: physicalMemory)
        let sampling = recommendedSampling
        return GenerationSettings(
            temperature: sampling.temperature,
            topP: sampling.topP,
            topK: sampling.topK,
            repetitionPenalty: sampling.repetitionPenalty,
            maxTokens: min(
                GenerationSettings.defaults.maxTokens,
                GenerationSettings.maxOutputTokens(for: context)),
            contextTokens: context,
            systemPrompt: ModelCatalog.defaultSystemPrompt(for: self)
        )
    }

    /// Whether long chats on this family compress their KV cache. Only
    /// families with a heavy full-attention cache qualify: MiniCPM5,
    /// Qwen3.5-4B, Spark-X2.6-4B and Nanbeige4.3.
    var supportsKVCompression: Bool { geometry.benefitsFromKVCompression }

    /// Whether the session for `settings` compresses its KV cache.
    func usesKVCompression(_ settings: GenerationSettings) -> Bool {
        settings.compressLongContext && supportsKVCompression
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
    static let qwen35FourBID = "qwen3.5-4b"
    static let qwen35TwoBID = "qwen3.5-2b"
    static let miniCPM5OneBID = "minicpm5-1b"
    static let miniCPM5TwoBID = "minicpm5-2b"
    static let sparkFourBID = "spark-x2.6-4b"
    static let sparkOnePointSevenBID = "spark-x2.6-1.7b"
    static let nanbeigeThreeBID = "nanbeige4.3-3b"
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
        isRecommended: true,
        revision: "91f34088d6946482cbcae11b85d4657093618c34"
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
        isOptiQ: true,
        revision: "82d0e45972a9343db2ab5534b257b2d6fb3edd46"
    )

    static let fiveBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-5bit",
        familyID: ModelFamily.textID,
        bits: 5,
        title: "LFM3-1.7B · 5-bit",
        shortTitle: "5-bit",
        note: String(localized: "Точнее 4-bit"),
        approximateSize: String(localized: "≈ 1,2 ГБ"),
        weightsBytes: 1_189_135_385,
        revision: "abaec11c2cb1054185008b34e0448be626bb0b99"
    )

    static let sixBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-6bit",
        familyID: ModelFamily.textID,
        bits: 6,
        title: "LFM3-1.7B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        approximateSize: String(localized: "≈ 1,4 ГБ"),
        weightsBytes: 1_405_187_179,
        revision: "7e92df02a197ab86eca60819c432994a16347b2b"
    )

    static let eightBit = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-8bit",
        familyID: ModelFamily.textID,
        bits: 8,
        title: "LFM3-1.7B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        approximateSize: String(localized: "≈ 1,8 ГБ"),
        weightsBytes: 1_837_290_805,
        revision: "4d6d94c9c2c2f249f1f740f4f08e071b0dbfe099"
    )

    static let textBF16 = ModelVariant(
        id: "LiquidAI/LFM3-1.7B-MLX-bf16",
        familyID: ModelFamily.textID,
        bits: 16,
        title: "LFM3-1.7B · BF16",
        shortTitle: "BF16",
        note: String(localized: "Референс, много памяти"),
        approximateSize: String(localized: "≈ 3,5 ГБ"),
        weightsBytes: 3_457_639_585,
        revision: "52041852d5b5c59bfe120c075d2744ab97959d91"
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
        revision: "7319a2eeba21b1e6f58468a5c91183a780319e31",
        extraRequiredFiles: ["processor_config.json", "optiq_vision.safetensors"],
        maxContextTokens: 131_072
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
        revision: "d0d7edaf1b462161720898e46687c6fdaae6caee",
        extraRequiredFiles: ["processor_config.json"],
        maxContextTokens: 131_072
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
        revision: "a533a106dda473d565d84b8a6ee19f502d6dbf95",
        extraRequiredFiles: ["processor_config.json"],
        maxContextTokens: 131_072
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
        revision: "dc1e22c62368e1ca6187eccda650a55819797906",
        extraRequiredFiles: ["processor_config.json"],
        maxContextTokens: 131_072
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
        revision: "6990b981e8235d1a41a3aa3c50b3402631659abb",
        extraRequiredFiles: ["processor_config.json"],
        maxContextTokens: 131_072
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
        revision: "e4b38de5f5930b0461a42ba52335f77a938979f2",
        extraRequiredFiles: ["processor_config.json"],
        maxContextTokens: 131_072
    )

    // MARK: Qwen3.5-4B

    static let qwen35FourB4Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-4B-4bit",
        familyID: ModelFamily.qwen35FourBID,
        bits: 4,
        title: "Qwen3.5-4B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        approximateSize: String(localized: "≈ 3,0 ГБ"),
        weightsBytes: 3_034_000_000,
        supportsImages: true,
        isRecommended: true,
        revision: "0e7ffd5c629ef7719d4cbc04069232580bfa9d9c",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35FourB
    )

    static let qwen35FourB6Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-4B-6bit",
        familyID: ModelFamily.qwen35FourBID,
        bits: 6,
        title: "Qwen3.5-4B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        approximateSize: String(localized: "≈ 4,1 ГБ"),
        weightsBytes: 4_085_000_000,
        supportsImages: true,
        revision: "fbb1092aa9daef007603ea9273cd24c225a409f1",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35FourB
    )

    static let qwen35FourB8Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-4B-8bit",
        familyID: ModelFamily.qwen35FourBID,
        bits: 8,
        title: "Qwen3.5-4B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        approximateSize: String(localized: "≈ 5,1 ГБ"),
        weightsBytes: 5_137_000_000,
        supportsImages: true,
        revision: "1704583a86670ba531b7f2c92530a2f725cfd45b",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35FourB
    )

    // MARK: Qwen3.5-2B

    static let qwen35TwoB4Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-2B-4bit",
        familyID: ModelFamily.qwen35TwoBID,
        bits: 4,
        title: "Qwen3.5-2B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        approximateSize: String(localized: "≈ 1,7 ГБ"),
        weightsBytes: 1_722_000_000,
        supportsImages: true,
        isRecommended: true,
        revision: "674aaa7240b91e8012fcad5d791b7dfe5ba90207",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35TwoB
    )

    static let qwen35TwoB6Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-2B-6bit",
        familyID: ModelFamily.qwen35TwoBID,
        bits: 6,
        title: "Qwen3.5-2B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        approximateSize: String(localized: "≈ 2,2 ГБ"),
        weightsBytes: 2_193_000_000,
        supportsImages: true,
        revision: "ba2bcf03dd5b502646de7e32b003cf538f2ca4d6",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35TwoB
    )

    static let qwen35TwoB8Bit = ModelVariant(
        id: "mlx-community/Qwen3.5-2B-8bit",
        familyID: ModelFamily.qwen35TwoBID,
        bits: 8,
        title: "Qwen3.5-2B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        approximateSize: String(localized: "≈ 2,7 ГБ"),
        weightsBytes: 2_663_000_000,
        supportsImages: true,
        revision: "562fb8ea19bbe7565a3ddf5b7d49899ea2c88d2b",
        extraRequiredFiles: ["processor_config.json", "preprocessor_config.json"],
        geometry: .qwen35TwoB
    )

    // MARK: MiniCPM5-1B

    static let miniCPM5OneB4Bit = ModelVariant(
        id: "openbmb/MiniCPM5-1B-MLX",
        familyID: ModelFamily.miniCPM5OneBID,
        bits: 4,
        title: "MiniCPM5-1B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        approximateSize: String(localized: "≈ 0,6 ГБ"),
        weightsBytes: 608_000_000,
        isRecommended: true,
        revision: "c973e24a2c77861038301f4e27d1b34a5931fc91",
        geometry: .miniCPM5OneB,
        maxContextTokens: 131_072
    )

    static let miniCPM5OneB8Bit = ModelVariant(
        id: "mlx-community/MiniCPM5-1B-8bit",
        familyID: ModelFamily.miniCPM5OneBID,
        bits: 8,
        title: "MiniCPM5-1B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        approximateSize: String(localized: "≈ 1,1 ГБ"),
        weightsBytes: 1_148_000_000,
        revision: "3d164befdfbe496a9e280704c42bcb34ebde9443",
        geometry: .miniCPM5OneB,
        maxContextTokens: 131_072
    )

    // MARK: MiniCPM5-2B

    static let miniCPM5TwoB4Bit = ModelVariant(
        id: "openbmb/MiniCPM5-2B-MLX",
        familyID: ModelFamily.miniCPM5TwoBID,
        bits: 4,
        title: "MiniCPM5-2B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        approximateSize: String(localized: "≈ 1,4 ГБ"),
        weightsBytes: 1_416_000_000,
        isRecommended: true,
        revision: "c8c072dbfbc5ce9c8faf3fbff9665b86fdc29c62",
        geometry: .miniCPM5TwoB,
        maxContextTokens: 131_072
    )

    static let miniCPM5TwoB8Bit = ModelVariant(
        id: "mlx-community/MiniCPM5-2B-8bit",
        familyID: ModelFamily.miniCPM5TwoBID,
        bits: 8,
        title: "MiniCPM5-2B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        approximateSize: String(localized: "≈ 2,7 ГБ"),
        weightsBytes: 2_674_000_000,
        revision: "2d20e8e672ce892d50f7265bfd3fc9b59b718f2a",
        geometry: .miniCPM5TwoB,
        maxContextTokens: 131_072
    )

    // MARK: Spark-X2.6-4B

    static let sparkFourBOptiQ4Bit = ModelVariant(
        id: "mlx-community/Spark-X2.6-4B-OptiQ-4bit",
        familyID: ModelFamily.sparkFourBID,
        bits: 4,
        title: "Spark-X2.6-4B · OptiQ 4-bit",
        shortTitle: "OptiQ 4-bit",
        note: String(localized: "Смешанная точность"),
        approximateSize: String(localized: "≈ 3,0 ГБ"),
        weightsBytes: 3_040_000_000,
        isOptiQ: true,
        revision: "6d83e911abefcbbb9c7c595e6517264f36db03dd",
        geometry: .sparkFourB,
        maxContextTokens: 1_048_576
    )

    static let sparkFourB4Bit = ModelVariant(
        id: "abenzerps/Spark-X2.6-4B-MLX-4bit",
        familyID: ModelFamily.sparkFourBID,
        bits: 4,
        title: "Spark-X2.6-4B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        approximateSize: String(localized: "≈ 2,3 ГБ"),
        weightsBytes: 2_316_000_000,
        isRecommended: true,
        revision: "253181296bd0c643880b0f64daa0049a42148d4a",
        geometry: .sparkFourB,
        maxContextTokens: 1_048_576
    )

    static let sparkFourB6Bit = ModelVariant(
        id: "abenzerps/Spark-X2.6-4B-MLX-6bit",
        familyID: ModelFamily.sparkFourBID,
        bits: 6,
        title: "Spark-X2.6-4B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        approximateSize: String(localized: "≈ 3,3 ГБ"),
        weightsBytes: 3_343_000_000,
        revision: "fa87cc418da5137cd21136e7ef41de055ead4ff2",
        geometry: .sparkFourB,
        maxContextTokens: 1_048_576
    )

    static let sparkFourB8Bit = ModelVariant(
        id: "abenzerps/Spark-X2.6-4B-MLX-8bit",
        familyID: ModelFamily.sparkFourBID,
        bits: 8,
        title: "Spark-X2.6-4B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        approximateSize: String(localized: "≈ 4,4 ГБ"),
        weightsBytes: 4_371_000_000,
        revision: "c82f9fceef5e5aba1dac60d5710dac631e24e519",
        geometry: .sparkFourB,
        maxContextTokens: 1_048_576
    )

    // MARK: Spark-X2.6-1.7B

    static let sparkOnePointSevenB4Bit = ModelVariant(
        id: "Oscilla/Spark-X2.6-1.7B-4bit-mlx",
        familyID: ModelFamily.sparkOnePointSevenBID,
        bits: 4,
        title: "Spark-X2.6-1.7B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "Базовый вариант"),
        approximateSize: String(localized: "≈ 1,0 ГБ"),
        weightsBytes: 961_000_000,
        isRecommended: true,
        revision: "0892e8bd13955b70c9e52183af661ba3833c62d3",
        geometry: .sparkOnePointSevenB,
        maxContextTokens: 1_048_576
    )

    static let sparkOnePointSevenB6Bit = ModelVariant(
        id: "alexLam03/Spark-X2.6-1.7B-6bit-mlx",
        familyID: ModelFamily.sparkOnePointSevenBID,
        bits: 6,
        title: "Spark-X2.6-1.7B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Выше точность"),
        approximateSize: String(localized: "≈ 1,4 ГБ"),
        weightsBytes: 1_387_673_908,
        revision: "ad63f1a7399fe2893cbbd9f4c1f4f6c5b59ef2c5",
        geometry: .sparkOnePointSevenB,
        maxContextTokens: 1_048_576
    )

    static let sparkOnePointSevenB8Bit = ModelVariant(
        id: "alexLam03/Spark-X2.6-1.7B-8bit-mlx",
        familyID: ModelFamily.sparkOnePointSevenBID,
        bits: 8,
        title: "Spark-X2.6-1.7B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        approximateSize: String(localized: "≈ 1,8 ГБ"),
        weightsBytes: 1_814_559_330,
        revision: "0447838c24d81ed3c0150ac47437d49f3a482b5f",
        geometry: .sparkOnePointSevenB,
        maxContextTokens: 1_048_576
    )

    // MARK: Nanbeige4.3-3B

    static let nanbeigeThreeB4Bit = ModelVariant(
        id: "barozp/Nanbeige4.3-3B-MLX-4bit",
        familyID: ModelFamily.nanbeigeThreeBID,
        bits: 4,
        title: "Nanbeige4.3-3B · 4-bit",
        shortTitle: "4-bit",
        note: String(localized: "QAT-конверсия INT4"),
        approximateSize: String(localized: "≈ 3,2 ГБ"),
        weightsBytes: 3_183_958_864,
        isRecommended: true,
        revision: "f7affb30904f89c90c3ec23e0412761af680acde",
        geometry: .nanbeigeThreeB,
        maxContextTokens: 524_288
    )

    static let nanbeigeThreeB6Bit = ModelVariant(
        id: "Kagandi/Nanbeige4.3-3B-oQ6",
        familyID: ModelFamily.nanbeigeThreeBID,
        bits: 6,
        title: "Nanbeige4.3-3B · 6-bit",
        shortTitle: "6-bit",
        note: String(localized: "Смешанная точность oQ"),
        approximateSize: String(localized: "≈ 3,5 ГБ"),
        weightsBytes: 3_491_994_554,
        revision: "54fe62dfa540b0bafe1dfba768c41f2a03f8fd66",
        geometry: .nanbeigeThreeB,
        maxContextTokens: 524_288
    )

    static let nanbeigeThreeB8Bit = ModelVariant(
        id: "barozp/Nanbeige4.3-3B-MLX-8bit",
        familyID: ModelFamily.nanbeigeThreeBID,
        bits: 8,
        title: "Nanbeige4.3-3B · 8-bit",
        shortTitle: "8-bit",
        note: String(localized: "Почти без потерь"),
        approximateSize: String(localized: "≈ 4,6 ГБ"),
        weightsBytes: 4_606_071_538,
        revision: "4ebb86aafcc08972156ba8e7610d9ad0714dbd2e",
        geometry: .nanbeigeThreeB,
        maxContextTokens: 524_288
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
                ModelFact(label: String(localized: "Параметры"), value: String(localized: "1,73B")),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "24 слоя: 13 conv, 5 sliding, 6 global")),
                ModelFact(label: String(localized: "Языки"), value: String(localized: "16, включая русский")),
                ModelFact(label: String(localized: "Лицензия"), value: "LFM Open License v1.0"),
            ],
            parameters: String(localized: "1,73B"),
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
            tagline: String(localized: "Понимает изображения и документы"),
            summary: String(localized: "Модель для локального понимания изображений: принимает текст и картинки в исходном разрешении. Языковая часть — LFM3, рядом собственный vision-энкодер на 164M параметров и проектор на 25M. Каждый блок 2×2 патча становится одним токеном."),
            highlights: [
                String(localized: "Видео модель тоже понимает, но в приложении его пока не прикрепить."),
                String(localized: "Thinking: рассуждает по шагам перед ответом, помогает со схемами, графиками и математикой."),
                String(localized: "Пространственное мышление: находит объекты и оценивает их расположение — основа для роботов."),
            ],
            caveat: String(localized: "Не рекомендуется для кодинга, многоходовых диалогов и сложных рассуждений."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: String(localized: "1,92B: 1,73B LM + 164M vision + 25M проектор")),
                ModelFact(label: "Vision", value: String(localized: "14 слоёв, патчи 16×16, 2D RoPE")),
                ModelFact(label: String(localized: "Вход"), value: String(localized: "Текст, изображения")),
                ModelFact(label: String(localized: "Лицензия"), value: "LFM Open License v1.0"),
            ],
            parameters: String(localized: "1,92B"),
            context: "128K",
            capability: String(localized: "Изображения"),
            hfURL: URL(string: "https://huggingface.co/LiquidAI/LFM3-VL-2B")!,
            variants: [
                .visionOptiQ4Bit, .visionFourBit, .visionFiveBit,
                .visionSixBit, .visionEightBit, .visionBF16
            ]
        ),
        ModelFamily(
            id: ModelFamily.qwen35FourBID,
            title: "Qwen3.5-4B",
            tagline: String(localized: "Мультимодальная модель с гибридным вниманием"),
            summary: String(localized: "Qwen3.5-4B отвечает на текст и изображения, поддерживает рассуждения и вызов инструментов. 32 слоя: 24 линейных Gated DeltaNet и 8 полных attention, контекст 262K. В 4-bit занимает около 3 ГБ."),
            highlights: [
                String(localized: "Гибридное внимание: линейные слои для длинного контекста и полные слои с RoPE."),
                String(localized: "Рассуждения, вызов инструментов и работа с изображениями."),
                String(localized: "Лицензия Apache 2.0, поддержка русского языка."),
            ],
            caveat: String(localized: "На телефоне 4-bit занимает около 3 ГБ; 8-bit лучше запускать на Mac."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "4B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "32 слоя: 24 linear attention, 8 full attention")),
                ModelFact(label: String(localized: "Вход"), value: String(localized: "Текст, изображения")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "4B",
            context: "262K",
            capability: String(localized: "Текст и изображения"),
            hfURL: URL(string: "https://huggingface.co/Qwen/Qwen3.5-4B")!,
            variants: [
                .qwen35FourB4Bit, .qwen35FourB6Bit, .qwen35FourB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.qwen35TwoBID,
            title: "Qwen3.5-2B",
            tagline: String(localized: "Компактная мультимодальная модель Qwen3.5"),
            summary: String(localized: "Qwen3.5-2B — младшая модель линейки: 24 слоя, 18 линейных и 6 полных attention, контекст 262K. Понимает текст и изображения, рассуждает и вызывает инструменты. В 4-bit занимает около 1,7 ГБ."),
            highlights: [
                String(localized: "Гибридные слои Gated DeltaNet и полного внимания при контексте 262K."),
                String(localized: "Рассуждения, вызов инструментов и работа с изображениями."),
                String(localized: "Компактный размер: 4-bit около 1,7 ГБ."),
            ],
            caveat: String(localized: "8-bit занимает около 2,7 ГБ — для телефона тяжелее 4-bit."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "2B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "24 слоя: 18 linear attention, 6 full attention")),
                ModelFact(label: String(localized: "Вход"), value: String(localized: "Текст, изображения")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "2B",
            context: "262K",
            capability: String(localized: "Текст и изображения"),
            hfURL: URL(string: "https://huggingface.co/Qwen/Qwen3.5-2B")!,
            variants: [
                .qwen35TwoB4Bit, .qwen35TwoB6Bit, .qwen35TwoB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.miniCPM5OneBID,
            title: "MiniCPM5-1B",
            tagline: String(localized: "Лёгкая текстовая модель для устройства"),
            summary: String(localized: "MiniCPM5-1B построена на архитектуре Llama: 24 слоя, GQA с двумя KV-головами, контекст 131K. Поддерживает рассуждения и вызов инструментов; 4-bit весит около 0,6 ГБ."),
            highlights: [
                String(localized: "Малый размер: 4-bit около 0,6 ГБ, подходит для iPhone."),
                String(localized: "Рассуждения и вызов инструментов через XML-формат function."),
                String(localized: "Контекст 131K и словарь 130 560 токенов."),
            ],
            caveat: String(localized: "Контекст ограничен 131K, а не 256K, как у LFM3."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "1B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "24 слоя Llama, 2 KV-головы")),
                ModelFact(label: String(localized: "Словарь"), value: String(localized: "130 560 токенов")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "1B",
            context: "131K",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/openbmb/MiniCPM5-1B")!,
            variants: [
                .miniCPM5OneB4Bit, .miniCPM5OneB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.miniCPM5TwoBID,
            title: "MiniCPM5-2B",
            tagline: String(localized: "Старшая модель MiniCPM5 для локальных задач"),
            summary: String(localized: "MiniCPM5-2B — 42 слоя Llama с GQA и контекстом 131K. Рассуждения, вызов инструментов, Apache 2.0; 4-bit занимает около 1,4 ГБ."),
            highlights: [
                String(localized: "42 слоя Llama и контекст 131K."),
                String(localized: "Рассуждения и вызов инструментов через XML-формат function."),
                String(localized: "Лицензия Apache 2.0, поддержка русского языка."),
            ],
            caveat: String(localized: "На телефоне 8-bit занимает около 2,7 ГБ."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "2B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "42 слоя Llama, 2 KV-головы")),
                ModelFact(label: String(localized: "Словарь"), value: String(localized: "130 560 токенов")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "2B",
            context: "131K",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/openbmb/MiniCPM5-2B")!,
            variants: [
                .miniCPM5TwoB4Bit, .miniCPM5TwoB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.sparkFourBID,
            title: "Spark-X2.6-4B",
            tagline: String(localized: "Модель с окном 1M и скользящим вниманием"),
            summary: String(localized: "Spark-X2.6-4B — 36 слоёв с чередованием: 27 слоёв со скользящим окном 512 и 9 полных слоёв внимания. Выходное гейтирование по головам, частичный RoPE 0.25, контекст до 1M, рассуждения и вызов инструментов."),
            highlights: [
                String(localized: "Гибридное внимание: скользящее окно 512 на большинстве слоёв снижает размер KV-кэша."),
                String(localized: "Частичный RoPE 0.25 на полных слоях и отдельная база 10 000 для скользящих."),
                String(localized: "Рассуждения и GLM4-совместимый вызов инструментов, Apache 2.0."),
            ],
            caveat: String(localized: "Окно 1M означает до 1 048 576 позиций, но KV-кэш всё равно ограничен настройками контекста."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "4B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "36 слоёв: 27 sliding 512 + 9 full")),
                ModelFact(label: String(localized: "Словарь"), value: String(localized: "131 072 токена")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "4B",
            context: "1M",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/XHToken/Spark-X2.6-4B")!,
            variants: [
                .sparkFourBOptiQ4Bit, .sparkFourB4Bit, .sparkFourB6Bit, .sparkFourB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.sparkOnePointSevenBID,
            title: "Spark-X2.6-1.7B",
            tagline: String(localized: "Компактный Spark-X2.6 с окном 1M"),
            summary: String(localized: "Spark-X2.6-1.7B — 28 слоёв: 21 скользящий с окном 512 и 7 полных. Гейтирование выхода по головам, частичный RoPE 0.25, контекст до 1M. 4-bit весит около 1 ГБ."),
            highlights: [
                String(localized: "Компактная версия гибридной архитектуры Spark-X2.6."),
                String(localized: "Рассуждения и GLM4-совместимый вызов инструментов."),
                String(localized: "Лицензия Apache 2.0, поддержка русского языка."),
            ],
            caveat: String(localized: "На телефоне длинный контекст быстро расходует память под KV-кэш."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: "1.7B"),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "28 слоёв: 21 sliding 512 + 7 full")),
                ModelFact(label: String(localized: "Словарь"), value: String(localized: "131 072 токена")),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "1.7B",
            context: "1M",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/XHToken/Spark-X2.6-1.7B")!,
            variants: [
                .sparkOnePointSevenB4Bit, .sparkOnePointSevenB6Bit, .sparkOnePointSevenB8Bit
            ]
        ),
        ModelFamily(
            id: ModelFamily.nanbeigeThreeBID,
            title: "Nanbeige4.3-3B",
            tagline: String(localized: "Петлевая агентская модель с контекстом 512K"),
            summary: String(localized: "Nanbeige4.3-3B — компактная агентская модель на петлевой (Looped) архитектуре: 22 слоя применяются дважды, всего 44 KV-кэша и 3B не-эмбеддинговых параметров. Контекст 512K, рассуждения, вызов инструментов в XML и лицензия Apache 2.0."),
            highlights: [
                String(localized: "Петлевой трансформер: 22 слоя с общими весами, два прохода на токен и отдельный KV-кэш на каждый проход."),
                String(localized: "Агентские сценарии: вызов инструментов в XML, кодинг, работа с документами и длинные многошаговые задачи."),
                String(localized: "Контекст 512K, режим без рассуждений и дистилляция от Nanbeige4.3-33B."),
            ],
            caveat: String(localized: "Официальные языки — английский и китайский; русский не заявлен. Петлевая архитектура удваивает KV-кэш: 4-bit весит около 3,2 ГБ."),
            facts: [
                ModelFact(label: String(localized: "Параметры"), value: String(localized: "3B без эмбеддингов (4,17B весов)")),
                ModelFact(label: String(localized: "Архитектура"), value: String(localized: "22 слоя × 2 прохода (Looped), 8 KV-голов, head_dim 128")),
                ModelFact(label: String(localized: "Контекст"), value: "512K"),
                ModelFact(label: String(localized: "Лицензия"), value: "Apache 2.0"),
            ],
            parameters: "3B",
            context: "512K",
            capability: String(localized: "Текст"),
            hfURL: URL(string: "https://huggingface.co/Nanbeige/Nanbeige4.3-3B")!,
            variants: [
                .nanbeigeThreeB4Bit, .nanbeigeThreeB6Bit, .nanbeigeThreeB8Bit
            ]
        )
    ]

    static let variants: [ModelVariant] = families.flatMap(\.variants)

    /// Distinct sampling recommendations; used to recognize untouched
    /// settings from another model when the active checkpoint changes.
    static let recommendedSamplings: [ModelSamplingPreset] = {
        var presets: [ModelSamplingPreset] = []
        for family in families {
            for variant in family.variants
            where !presets.contains(variant.recommendedSampling) {
                presets.append(variant.recommendedSampling)
            }
        }
        return presets
    }()

    /// What runs when nothing was ever chosen.
    static let defaultVariant = ModelVariant.fourBit

    /// The first model to suggest. 4-bit loses 6–9 points on GSM8K and IFEval
    /// against the original, 6-bit loses nothing and needs 0.3 GB more
    /// (`Benchmarks/SUMMARY.md`), so it goes to devices with 8 GB, which
    /// report a little less.
    static func suggestedVariant(
        physicalMemory: Int = Int(ProcessInfo.processInfo.physicalMemory)
    ) -> ModelVariant {
        physicalMemory >= 7 << 30 ? .sixBit : .fourBit
    }

    /// Default KV-cache capacity. Text checkpoints support 256K positions and
    /// LFM3-VL supports 128K; users can raise this in Settings on devices with
    /// enough memory.
    static let defaultContextTokens = 8192
    static let systemPrompt = String(
        localized: "Ты — полезный ассистент. Отвечай на языке пользователя. Отвечай кратко и по делу.")
    /// Model-facing default for checkpoints that understand English better
    /// than Russian. Kept in English on purpose: it is sent to the model.
    static let englishSystemPrompt =
        "You are a helpful assistant. Answer in the user's language. Be concise and accurate."

    static func defaultSystemPrompt(for variant: ModelVariant?) -> String {
        variant?.prefersEnglishInstructions == true ? englishSystemPrompt : systemPrompt
    }

    static func isDefaultSystemPrompt(_ prompt: String) -> Bool {
        prompt == systemPrompt || prompt == englishSystemPrompt
    }

    static func family(for variant: ModelVariant) -> ModelFamily? {
        families.first { $0.id == variant.familyID }
    }
}

/// Geometry of a checkpoint, used for layer counts and KV-cache estimates.
///
/// Full-attention layers grow with the context, sliding layers stay capped at their
/// window, and hybrid models keep a fixed state per linear-attention layer.
nonisolated struct ModelGeometry: Hashable, Sendable {
    let layerCount: Int
    let fullAttentionLayers: Int
    let slidingAttentionLayers: Int
    let slidingWindow: Int
    let linearAttentionLayers: Int
    /// Conv and recurrent state of one linear-attention layer, in bytes.
    let linearStateBytesPerLayer: Int
    let kvHeads: Int
    let headDim: Int

    init(
        layerCount: Int,
        fullAttentionLayers: Int? = nil,
        slidingAttentionLayers: Int = 0,
        slidingWindow: Int = 0,
        linearAttentionLayers: Int = 0,
        linearStateBytesPerLayer: Int = 0,
        kvHeads: Int,
        headDim: Int
    ) {
        self.layerCount = layerCount
        self.fullAttentionLayers =
            fullAttentionLayers
            ?? max(0, layerCount - slidingAttentionLayers - linearAttentionLayers)
        self.slidingAttentionLayers = slidingAttentionLayers
        self.slidingWindow = slidingWindow
        self.linearAttentionLayers = linearAttentionLayers
        self.linearStateBytesPerLayer = linearStateBytesPerLayer
        self.kvHeads = kvHeads
        self.headDim = headDim
    }

    var kvBytesPerTokenPerLayer: Int {
        2 * kvHeads * headDim * 2
    }

    /// fp16 bytes the full-attention layers add per token; the part of the
    /// cache that grows with the chat and that compression shrinks.
    var fullAttentionBytesPerToken: Int {
        fullAttentionLayers * kvBytesPerTokenPerLayer
    }

    var benefitsFromKVCompression: Bool {
        fullAttentionBytesPerToken >= KVCompression.minimumBytesPerToken
    }

    /// Steady-state cache once a long chat compressed it. Sliding-window and
    /// recurrent state stay fp16. The memory gate keeps using the fp16 size:
    /// a rebuilt session prefills its history at full precision and briefly
    /// holds both copies while converting.
    func compressedKVCacheBytes(contextTokens: Int) -> Int {
        let tokens = max(0, contextTokens)
        let raw = kvCacheBytes(contextTokens: tokens)
        guard benefitsFromKVCompression, tokens > KVCompression.startTokens else { return raw }
        let full = tokens * fullAttentionBytesPerToken
        return raw - full + Int((Double(full) / KVCompression.ratio).rounded(.up))
    }

    func kvCacheBytes(contextTokens: Int) -> Int {
        let tokens = max(0, contextTokens)
        let slidingTokens = slidingWindow > 0 ? min(tokens, slidingWindow) : 0
        let attention =
            (fullAttentionLayers * tokens + slidingAttentionLayers * slidingTokens)
            * kvBytesPerTokenPerLayer
        let linear =
            tokens > 0 ? linearAttentionLayers * linearStateBytesPerLayer : 0
        return attention + linear
    }

    /// LFM3-1.7B / LFM3-VL-2B: 13 conv, 5 sliding (256), 6 global layers.
    /// Each conv layer keeps `conv_L_cache - 1 = 6` hidden states of 2048
    /// fp16 values: 24,576 bytes per layer.
    static let lfm3 = ModelGeometry(
        layerCount: 24,
        fullAttentionLayers: 6,
        slidingAttentionLayers: 5,
        slidingWindow: 256,
        linearAttentionLayers: 13,
        linearStateBytesPerLayer: 24_576,
        kvHeads: 4,
        headDim: 128
    )

    /// Qwen3.5-4B: 32 layers, 8 full attention + 24 Gated DeltaNet linear layers.
    static let qwen35FourB = ModelGeometry(
        layerCount: 32,
        fullAttentionLayers: 8,
        linearAttentionLayers: 24,
        linearStateBytesPerLayer: 49_152 + 2_097_152,
        kvHeads: 4,
        headDim: 256
    )

    /// Qwen3.5-2B: 24 layers, 6 full attention + 18 Gated DeltaNet linear layers.
    static let qwen35TwoB = ModelGeometry(
        layerCount: 24,
        fullAttentionLayers: 6,
        linearAttentionLayers: 18,
        linearStateBytesPerLayer: 36_864 + 1_048_576,
        kvHeads: 2,
        headDim: 256
    )

    static let miniCPM5OneB = ModelGeometry(
        layerCount: 24, kvHeads: 2, headDim: 128)
    static let miniCPM5TwoB = ModelGeometry(
        layerCount: 42, kvHeads: 2, headDim: 128)

    /// Spark-X2.6-4B: 36 layers, every fourth full attention, 512-token window.
    static let sparkFourB = ModelGeometry(
        layerCount: 36,
        fullAttentionLayers: 9,
        slidingAttentionLayers: 27,
        slidingWindow: 512,
        kvHeads: 4,
        headDim: 256
    )

    /// Spark-X2.6-1.7B: 28 layers, every fourth full attention, 512-token window.
    static let sparkOnePointSevenB = ModelGeometry(
        layerCount: 28,
        fullAttentionLayers: 7,
        slidingAttentionLayers: 21,
        slidingWindow: 512,
        kvHeads: 2,
        headDim: 256
    )

    /// Nanbeige4.3-3B: 22 layers applied twice by the Looped Transformer, so
    /// every layer owns two KV slots (44 caches total). 8 KV heads × 128.
    static let nanbeigeThreeB = ModelGeometry(
        layerCount: 44,
        kvHeads: 8,
        headDim: 128
    )
}
