import Foundation

/// User-controlled memory policy. Stored separately from generation settings
/// so disabling memory never touches chat history or model parameters.
nonisolated struct MemorySettings: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var autoExtraction: Bool
    var semanticRetrieval: Bool
    var naturalLanguageFallback: Bool
    var maxActiveMemories: Int
    var retrievalTokenBudget: Int
    var retentionDays: Int
    var embeddingModelID: String
    var embeddingDimensions: Int
    /// Index every enabled conversation into raw searchable excerpts.
    var indexHistory: Bool
    /// Include relevant excerpts from other conversations in the prompt.
    var historyRetrieval: Bool

    static let defaults = MemorySettings(
        isEnabled: false,
        autoExtraction: false,
        semanticRetrieval: true,
        naturalLanguageFallback: true,
        maxActiveMemories: 2_000,
        retrievalTokenBudget: 500,
        retentionDays: 180,
        embeddingModelID: MemoryEmbeddingModel.repositoryID,
        embeddingDimensions: 768,
        indexHistory: true,
        historyRetrieval: true
    )

    static let activeLimitOptions = [500, 1_000, 2_000, 5_000]
    static let retentionOptions = [30, 90, 180, 365, 0]
    static let dimensionOptions = [128, 256, 512, 768]
    static let tokenBudgetOptions = [250, 500, 750, 1_000]

    init(
        isEnabled: Bool,
        autoExtraction: Bool,
        semanticRetrieval: Bool,
        naturalLanguageFallback: Bool,
        maxActiveMemories: Int,
        retrievalTokenBudget: Int,
        retentionDays: Int,
        embeddingModelID: String,
        embeddingDimensions: Int,
        indexHistory: Bool = true,
        historyRetrieval: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.autoExtraction = autoExtraction
        self.semanticRetrieval = semanticRetrieval
        self.naturalLanguageFallback = naturalLanguageFallback
        self.maxActiveMemories = maxActiveMemories
        self.retrievalTokenBudget = retrievalTokenBudget
        self.retentionDays = retentionDays
        self.embeddingModelID = embeddingModelID
        self.embeddingDimensions = embeddingDimensions
        self.indexHistory = indexHistory
        self.historyRetrieval = historyRetrieval
    }

    /// Decode missing keys with defaults: memory settings will gain options
    /// after the first release, and an old blob must not reset the master switch.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Self.defaults
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? fallback.isEnabled
        autoExtraction =
            try container.decodeIfPresent(Bool.self, forKey: .autoExtraction)
            ?? fallback.autoExtraction
        semanticRetrieval =
            try container.decodeIfPresent(Bool.self, forKey: .semanticRetrieval)
            ?? fallback.semanticRetrieval
        naturalLanguageFallback =
            try container.decodeIfPresent(Bool.self, forKey: .naturalLanguageFallback)
            ?? fallback.naturalLanguageFallback
        maxActiveMemories =
            try container.decodeIfPresent(Int.self, forKey: .maxActiveMemories)
            ?? fallback.maxActiveMemories
        retrievalTokenBudget =
            try container.decodeIfPresent(Int.self, forKey: .retrievalTokenBudget)
            ?? fallback.retrievalTokenBudget
        retentionDays =
            try container.decodeIfPresent(Int.self, forKey: .retentionDays)
            ?? fallback.retentionDays
        embeddingModelID =
            try container.decodeIfPresent(String.self, forKey: .embeddingModelID)
            ?? fallback.embeddingModelID
        embeddingDimensions =
            try container.decodeIfPresent(Int.self, forKey: .embeddingDimensions)
            ?? fallback.embeddingDimensions
        indexHistory =
            try container.decodeIfPresent(Bool.self, forKey: .indexHistory)
            ?? fallback.indexHistory
        historyRetrieval =
            try container.decodeIfPresent(Bool.self, forKey: .historyRetrieval)
            ?? fallback.historyRetrieval
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case autoExtraction
        case semanticRetrieval
        case naturalLanguageFallback
        case maxActiveMemories
        case retrievalTokenBudget
        case retentionDays
        case embeddingModelID
        case embeddingDimensions
        case indexHistory
        case historyRetrieval
    }

    func sanitized() -> MemorySettings {
        var copy = self
        if !Self.activeLimitOptions.contains(copy.maxActiveMemories) {
            copy.maxActiveMemories = Self.defaults.maxActiveMemories
        }
        copy.retrievalTokenBudget = min(max(copy.retrievalTokenBudget, 100), 2_000)
        if !Self.retentionOptions.contains(copy.retentionDays) {
            copy.retentionDays = Self.defaults.retentionDays
        }
        if !Self.dimensionOptions.contains(copy.embeddingDimensions) {
            copy.embeddingDimensions = Self.defaults.embeddingDimensions
        }
        if copy.embeddingModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.embeddingModelID = Self.defaults.embeddingModelID
        }
        return copy
    }

    func isEnabled(for conversation: StoredConversation?) -> Bool {
        guard isEnabled else { return false }
        guard let override = conversation?.memoryEnabled else { return true }
        return override
    }

    static func load() -> MemorySettings {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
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

    private static let storageKey = "memorySettings.v1"
}
