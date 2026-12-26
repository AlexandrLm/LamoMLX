import Foundation

/// One model the app can answer with: a downloadable checkpoint, or the model
/// built into the system (`isSystem`). Text and vision models share the LFM3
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
    private let trainedContextTokens: Int

    init(
        id: String,
        familyID: String,
        bits: Int,
        title: String,
        shortTitle: String,
        note: String,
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
        self.weightsBytes = weightsBytes
        self.supportsImages = supportsImages
        self.isRecommended = isRecommended
        self.isOptiQ = isOptiQ
        self.revision = revision
        self.extraRequiredFiles = extraRequiredFiles
        self.geometry = geometry
        trainedContextTokens = maxContextTokens
    }

    /// The model of iOS and macOS: no files, no MLX, answered by
    /// `SystemModelEngine`.
    var isSystem: Bool { familyID == ModelFamily.appleID }

    /// Largest context window the checkpoint was trained for. The system
    /// reports the window of its own model, and only once that is ready.
    var maxContextTokens: Int { isSystem ? SystemModel.contextTokens : trainedContextTokens }

    /// Checkpoints whose model cards declare English and Chinese only. They
    /// answer Russian prompts acceptably, but a Russian system instruction
    /// derails reasoning in the small quantized variants. The system model
    /// knows more languages, but not Russian, and follows English best.
    var prefersEnglishInstructions: Bool {
        switch familyID {
        case ModelFamily.miniCPM5OneBID, ModelFamily.miniCPM5TwoBID,
            ModelFamily.sparkFourBID, ModelFamily.sparkOnePointSevenBID,
            ModelFamily.nanbeigeThreeBID, ModelFamily.appleID:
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

    /// Whether the model can think before it answers.
    var supportsReasoning: Bool { !isSystem }

    /// Context presets that fit the checkpoint's trained window. The window of
    /// the system model is not ours to choose.
    var contextOptions: [Int] {
        if isSystem { return [maxContextTokens] }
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
        case ModelFamily.appleID:
            return .systemChoice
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
        case ModelFamily.appleID:
            return String(localized: "Пока вы ничего не меняли, параметры выбирает система.")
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
        // The window of the system model takes none of the app's memory.
        if isSystem { return maxContextTokens }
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

    /// The download, as every screen shows it.
    var approximateSize: String {
        isSystem
            ? String(localized: "Встроена в систему")
            : ByteSizeFormatter.approximate(weightsBytes)
    }

    /// BF16 and the larger 8-bit vision checkpoint are a poor fit for phones.
    var isHeavy: Bool { weightsBytes >= 2_000_000_000 }

    var hfURL: URL {
        URL(string: "https://huggingface.co/\(id)") ?? URL(string: "https://huggingface.co")!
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

    /// The system model runs in a process of its own: nothing to count here.
    static let none = ModelGeometry(layerCount: 0, kvHeads: 0, headDim: 0)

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
