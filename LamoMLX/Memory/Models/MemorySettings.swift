import Foundation

/// Storage policy for the passive memory index. Memory is always on: every
/// successful turn is stored and embedded, but nothing is injected into the
/// prompt. A future tool reads the store on demand.
nonisolated struct MemorySettings: Codable, Equatable, Sendable {
    var maxActiveMemories: Int
    var retentionDays: Int
    var embeddingModelID: String
    var embeddingDimensions: Int

    static let defaults = MemorySettings(
        maxActiveMemories: 2_000,
        retentionDays: 180,
        embeddingModelID: MemoryEmbeddingModel.repositoryID,
        embeddingDimensions: 768
    )

    static let activeLimitOptions = [500, 1_000, 2_000, 5_000]
    static let retentionOptions = [30, 90, 180, 365, 0]
    static let dimensionOptions = [128, 256, 512, 768]

    init(
        maxActiveMemories: Int,
        retentionDays: Int,
        embeddingModelID: String,
        embeddingDimensions: Int
    ) {
        self.maxActiveMemories = maxActiveMemories
        self.retentionDays = retentionDays
        self.embeddingModelID = embeddingModelID
        self.embeddingDimensions = embeddingDimensions
    }

    /// Decode missing keys with defaults. Old blobs still contain retrieval
    /// switches; they are ignored and every chat is indexed from now on.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Self.defaults
        maxActiveMemories =
            try container.decodeIfPresent(Int.self, forKey: .maxActiveMemories)
            ?? fallback.maxActiveMemories
        retentionDays =
            try container.decodeIfPresent(Int.self, forKey: .retentionDays)
            ?? fallback.retentionDays
        embeddingModelID =
            try container.decodeIfPresent(String.self, forKey: .embeddingModelID)
            ?? fallback.embeddingModelID
        embeddingDimensions =
            try container.decodeIfPresent(Int.self, forKey: .embeddingDimensions)
            ?? fallback.embeddingDimensions
    }

    private enum CodingKeys: String, CodingKey {
        case maxActiveMemories
        case retentionDays
        case embeddingModelID
        case embeddingDimensions
    }

    func sanitized() -> MemorySettings {
        var copy = self
        if !Self.activeLimitOptions.contains(copy.maxActiveMemories) {
            copy.maxActiveMemories = Self.defaults.maxActiveMemories
        }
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
