import Foundation

/// Storage policy for the passive memory index. Memory is always on: every
/// successful turn is stored and embedded, but nothing is injected into the
/// prompt. A future tool reads the store on demand.
nonisolated struct MemorySettings: Codable, Equatable, Sendable {
    /// Matryoshka-truncated size of the vectors stored in `memory.sqlite`.
    /// The dimension is part of the embedding-space identity, so it stays
    /// fixed: a user-facing choice would silently fragment the index into
    /// separate spaces that cannot be compared.
    static let embeddingDimension = 256

    var maxActiveMemories: Int
    var retentionDays: Int
    var embeddingModelID: String

    static let defaults = MemorySettings(
        maxActiveMemories: 2_000,
        retentionDays: 180,
        embeddingModelID: MemoryEmbeddingModel.repositoryID
    )

    static let activeLimitOptions = [500, 1_000, 2_000, 5_000]
    static let retentionOptions = [30, 90, 180, 365, 0]

    init(
        maxActiveMemories: Int,
        retentionDays: Int,
        embeddingModelID: String
    ) {
        self.maxActiveMemories = maxActiveMemories
        self.retentionDays = retentionDays
        self.embeddingModelID = embeddingModelID
    }

    /// Decode missing keys with defaults. Old blobs still contain retrieval
    /// switches and a configurable embedding dimension; both are ignored.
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
    }

    private enum CodingKeys: String, CodingKey {
        case maxActiveMemories
        case retentionDays
        case embeddingModelID
    }

    func sanitized() -> MemorySettings {
        var copy = self
        if !Self.activeLimitOptions.contains(copy.maxActiveMemories) {
            copy.maxActiveMemories = Self.defaults.maxActiveMemories
        }
        if !Self.retentionOptions.contains(copy.retentionDays) {
            copy.retentionDays = Self.defaults.retentionDays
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
