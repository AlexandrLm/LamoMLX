import Foundation

#if os(iOS)
    import os
#endif

/// Sampling preset recommended by one model family. Only the parameters a
/// model card publishes live here; output and context limits are separate.
nonisolated struct ModelSamplingPreset: Hashable, Sendable {
    let temperature: Float
    let topP: Float
    let topK: Int
    let repetitionPenalty: Float
}

/// Long-context KV-cache compression (TurboQuant `turbo8v3`: affine 8-bit
/// keys, 3-bit values; near-lossless in mlx-swift-lm's measurements).
///
/// Used only by families whose full-attention cache grows fast enough to
/// matter (`ModelGeometry.benefitsFromKVCompression`). The cache stays fp16
/// until it holds `startTokens`, so short chats keep full decode speed and
/// exact attention; compressed decode is roughly a quarter slower.
nonisolated enum KVCompression {
    /// Full-attention KV size reduction from mlx-swift-lm's scheme table.
    static let ratio = 2.75
    /// The cache converts once it holds more than this many tokens.
    static let startTokens = 4_096
    /// Families below this fp16 full-attention cost per token save only tens
    /// of megabytes on a typical window, not worth the slower decode.
    static let minimumBytesPerToken = 20 * 1_024
}

/// Editable generation parameters and system instructions, persisted between
/// launches. The defaults match the values the app used before the settings
/// screen became editable.
nonisolated struct GenerationSettings: Codable, Equatable, Sendable {
    var temperature: Float
    var topP: Float
    var topK: Int
    var repetitionPenalty: Float
    var maxTokens: Int
    var contextTokens: Int
    /// Instructions prepended to every chat session. An empty value disables
    /// the system message entirely.
    var systemPrompt: String
    /// The model may think before answering. Off answers sooner and uses
    /// fewer tokens; every catalog family can switch it per request.
    var thinkingEnabled: Bool
    /// Compress the KV cache of a long chat. Takes effect only on families
    /// where `ModelVariant.supportsKVCompression`; elsewhere it is ignored.
    var compressLongContext: Bool
    /// Repository of the drafter that speeds up answers, or nil for none.
    /// `ChatModel.sessionSettings` fills it in from `DraftSelection` on the way
    /// to the engine; it is not saved with the parameters.
    var draftModelID: String?

    static let defaults = GenerationSettings(
        temperature: 0.1,
        topP: 1.0,
        topK: 50,
        repetitionPenalty: 1.1,
        maxTokens: 4096,
        contextTokens: ModelCatalog.defaultContextTokens,
        systemPrompt: ModelCatalog.systemPrompt
    )

    static let contextOptions = [
        2048, 4096, 8192, 16_384, 32_768, 65_536, 131_072, 262_144, 524_288,
        1_048_576,
    ]

    /// The answer may use the whole context window. Prompt and answer share
    /// the KV cache, so a huge answer budget can rotate earlier prompt tokens
    /// out; the settings screen shows the answer/context share to make that
    /// tradeoff visible instead of hiding it behind a small ceiling.
    static func maxOutputTokens(for contextTokens: Int) -> Int {
        max(128, contextTokens)
    }

    init(
        temperature: Float,
        topP: Float,
        topK: Int,
        repetitionPenalty: Float,
        maxTokens: Int,
        contextTokens: Int,
        systemPrompt: String = ModelCatalog.systemPrompt,
        thinkingEnabled: Bool = true,
        compressLongContext: Bool = true,
        draftModelID: String? = nil
    ) {
        self.temperature = temperature
        self.topP = topP
        self.topK = topK
        self.repetitionPenalty = repetitionPenalty
        self.maxTokens = maxTokens
        self.contextTokens = contextTokens
        self.systemPrompt = systemPrompt
        self.thinkingEnabled = thinkingEnabled
        self.compressLongContext = compressLongContext
        self.draftModelID = draftModelID
    }

    /// Settings saved before newer keys existed do not contain them, so fall
    /// back to defaults instead of resetting the whole configuration.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        temperature = try container.decode(Float.self, forKey: .temperature)
        topP = try container.decode(Float.self, forKey: .topP)
        topK = try container.decode(Int.self, forKey: .topK)
        repetitionPenalty = try container.decode(Float.self, forKey: .repetitionPenalty)
        maxTokens = try container.decode(Int.self, forKey: .maxTokens)
        contextTokens = try container.decode(Int.self, forKey: .contextTokens)
        systemPrompt =
            try container.decodeIfPresent(String.self, forKey: .systemPrompt)
            ?? ModelCatalog.systemPrompt
        thinkingEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .thinkingEnabled) ?? true
        compressLongContext =
            try container.decodeIfPresent(Bool.self, forKey: .compressLongContext) ?? true
    }

    private enum CodingKeys: String, CodingKey {
        case temperature
        case topP
        case topK
        case repetitionPenalty
        case maxTokens
        case contextTokens
        case systemPrompt
        case thinkingEnabled
        case compressLongContext
    }

    var estimatedKVCacheBytes: Int {
        estimatedKVCacheBytes(geometry: .lfm3)
    }

    func estimatedKVCacheBytes(geometry: ModelGeometry) -> Int {
        geometry.kvCacheBytes(contextTokens: contextTokens)
    }

    /// `nil` lets the chat session omit the system message when the field is
    /// blank instead of sending an empty instruction.
    var effectiveSystemPrompt: String? {
        let trimmed = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func matchesSampling(_ preset: ModelSamplingPreset) -> Bool {
        abs(temperature - preset.temperature) < 0.0001
            && abs(topP - preset.topP) < 0.0001
            && topK == preset.topK
            && abs(repetitionPenalty - preset.repetitionPenalty) < 0.0001
    }

    func matchesSampling(_ other: GenerationSettings) -> Bool {
        matchesSampling(
            ModelSamplingPreset(
                temperature: other.temperature,
                topP: other.topP,
                topK: other.topK,
                repetitionPenalty: other.repetitionPenalty))
    }

    mutating func applySampling(_ preset: ModelSamplingPreset) {
        temperature = preset.temperature
        topP = preset.topP
        topK = preset.topK
        repetitionPenalty = preset.repetitionPenalty
    }

    /// Code repeats itself, and an edit repeats the file word for word: a
    /// penalty for that and a high temperature both spoil it.
    func forCode() -> GenerationSettings {
        var copy = self
        copy.repetitionPenalty = 1
        copy.temperature = min(copy.temperature, 0.2)
        return copy
    }

    func sanitized() -> GenerationSettings {
        var copy = self
        copy.temperature = min(max(copy.temperature, 0), 2)
        copy.topP = min(max(copy.topP, 0.1), 1)
        copy.topK = min(max(copy.topK, 0), 100)
        copy.repetitionPenalty = min(max(copy.repetitionPenalty, 1), 1.5)
        if !Self.contextOptions.contains(copy.contextTokens) {
            copy.contextTokens = ModelCatalog.defaultContextTokens
        }
        copy.maxTokens = min(
            max(copy.maxTokens, 128), Self.maxOutputTokens(for: copy.contextTokens))
        return copy
    }

    static func load(defaults: UserDefaults = .standard) -> GenerationSettings {
        guard let data = defaults.data(forKey: storageKey),
            let decoded = try? JSONDecoder().decode(Self.self, from: data)
        else {
            return .defaults
        }
        return decoded.sanitized()
    }

    func save(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private static let storageKey = "generationSettings.v1"
}

/// Generation settings remembered per model family, so LFM3 keeps its
/// near-greedy sampling and Qwen3.5 its own values when the user switches
/// between them. The system prompt is shared and not taken from here.
nonisolated enum FamilySettingsStore {
    static let storageKey = "generationSettings.byFamily.v1"

    static func load(
        familyID: String, defaults: UserDefaults = .standard
    ) -> GenerationSettings? {
        guard let data = all(defaults)[familyID],
            let settings = try? JSONDecoder().decode(GenerationSettings.self, from: data)
        else { return nil }
        return settings.sanitized()
    }

    static func save(
        _ settings: GenerationSettings, familyID: String, defaults: UserDefaults = .standard
    ) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        var stored = all(defaults)
        stored[familyID] = data
        defaults.set(stored, forKey: storageKey)
    }

    static func remove(familyID: String, defaults: UserDefaults = .standard) {
        var stored = all(defaults)
        stored[familyID] = nil
        defaults.set(stored, forKey: storageKey)
    }

    static func storedFamilyIDs(defaults: UserDefaults = .standard) -> Set<String> {
        Set(all(defaults).keys)
    }

    private static func all(_ defaults: UserDefaults) -> [String: Data] {
        defaults.dictionary(forKey: storageKey) as? [String: Data] ?? [:]
    }
}


/// Caps weights plus KV cache at a share of physical RAM so the system and
/// MLX working memory keep headroom. iOS kills apps sooner than macOS, so it
/// gets the stricter share.
nonisolated enum GenerationMemoryBudget {
    #if os(iOS)
        static let residentFraction = 0.50
        /// Prefill activations, tokenizer buffers, and MLX working tensors.
        /// On a phone this must stay free beside weights and the KV cache, or
        /// Jetsam kills the app on the first message.
        static let runtimeReserveBytes = 512 * 1024 * 1024
        /// Last-chance headroom before starting a stream.
        static let minimumSendBytes = 256 * 1024 * 1024
    #else
        static let residentFraction = 0.60
        static let runtimeReserveBytes = 0
        static let minimumSendBytes = 0
    #endif

    static func limitBytes(
        physicalMemory: Int,
        fraction: Double = residentFraction
    ) -> Int {
        guard physicalMemory > 0, fraction > 0 else { return 0 }
        return Int(Double(physicalMemory) * fraction)
    }

    static func usedBytes(
        weightsBytes: Int,
        geometry: ModelGeometry,
        contextTokens: Int
    ) -> Int {
        max(0, weightsBytes) + geometry.kvCacheBytes(contextTokens: contextTokens)
    }

    /// Total bytes that must fit into the process budget, including the
    /// working-memory reserve on iOS.
    static func requiredBytes(
        weightsBytes: Int,
        geometry: ModelGeometry,
        contextTokens: Int
    ) -> Int {
        usedBytes(
            weightsBytes: weightsBytes, geometry: geometry,
            contextTokens: contextTokens) + runtimeReserveBytes
    }

    static func fits(
        weightsBytes: Int,
        geometry: ModelGeometry,
        contextTokens: Int,
        physicalMemory: Int,
        fraction: Double = residentFraction
    ) -> Bool {
        requiredBytes(
            weightsBytes: weightsBytes, geometry: geometry,
            contextTokens: contextTokens)
            <= limitBytes(physicalMemory: physicalMemory, fraction: fraction)
    }

    /// Remaining memory the OS allows this process to allocate, in bytes.
    /// Available only on iOS; nil on macOS and in tests.
    static var availableBytes: Int? {
        #if os(iOS)
            let available = Int(os_proc_available_memory())
            return available > 0 ? available : nil
        #else
            return nil
        #endif
    }
}
