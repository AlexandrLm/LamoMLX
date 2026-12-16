import Foundation

/// Sampling preset recommended by one model family. Only the parameters a
/// model card publishes live here; output and context limits are separate.
nonisolated struct ModelSamplingPreset: Hashable, Sendable {
    let temperature: Float
    let topP: Float
    let topK: Int
    let repetitionPenalty: Float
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
        4096, 8192, 16_384, 32_768, 65_536, 131_072, 262_144, 524_288,
        1_048_576,
    ]

    /// A single answer beyond this is impractical on device even though the
    /// checkpoints accept far more positions.
    static let maxOutputTokensCeiling = 32_768

    /// The answer shares the KV cache with the rendered prompt and history.
    /// Reserving this much keeps the settings from promising the whole context
    /// to the answer; the actual prompt can still be larger.
    static let promptReserveTokens = 1_024

    static func maxOutputTokens(for contextTokens: Int) -> Int {
        min(maxOutputTokensCeiling, max(128, contextTokens - promptReserveTokens))
    }

    init(
        temperature: Float,
        topP: Float,
        topK: Int,
        repetitionPenalty: Float,
        maxTokens: Int,
        contextTokens: Int,
        systemPrompt: String = ModelCatalog.systemPrompt
    ) {
        self.temperature = temperature
        self.topP = topP
        self.topK = topK
        self.repetitionPenalty = repetitionPenalty
        self.maxTokens = maxTokens
        self.contextTokens = contextTokens
        self.systemPrompt = systemPrompt
    }

    /// Settings saved before the prompt became editable do not contain the
    /// key, so fall back to the built-in instructions instead of resetting the
    /// whole configuration.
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
    }

    private enum CodingKeys: String, CodingKey {
        case temperature
        case topP
        case topK
        case repetitionPenalty
        case maxTokens
        case contextTokens
        case systemPrompt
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

    static func load() -> GenerationSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
            let decoded = try? JSONDecoder().decode(Self.self, from: data)
        else {
            return .defaults
        }
        return decoded.sanitized()
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    private static let storageKey = "generationSettings.v1"
}


/// Caps weights plus KV cache at a share of physical RAM so the system and
/// MLX working memory keep headroom. iOS kills apps sooner than macOS, so it
/// gets the stricter share.
nonisolated enum GenerationMemoryBudget {
    #if os(iOS)
        static let residentFraction = 0.50
    #else
        static let residentFraction = 0.60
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

    static func fits(
        weightsBytes: Int,
        geometry: ModelGeometry,
        contextTokens: Int,
        physicalMemory: Int,
        fraction: Double = residentFraction
    ) -> Bool {
        usedBytes(
            weightsBytes: weightsBytes, geometry: geometry,
            contextTokens: contextTokens)
            <= limitBytes(physicalMemory: physicalMemory, fraction: fraction)
    }
}
