import Foundation

/// Editable generation parameters, persisted between launches. The defaults
/// match the values the app used before the settings screen became editable.
nonisolated struct GenerationSettings: Codable, Equatable, Sendable {
    var temperature: Float
    var topP: Float
    var topK: Int
    var repetitionPenalty: Float
    var maxTokens: Int
    var contextTokens: Int

    static let defaults = GenerationSettings(
        temperature: 0.1,
        topP: 1.0,
        topK: 50,
        repetitionPenalty: 1.1,
        maxTokens: 4096,
        contextTokens: ModelCatalog.defaultContextTokens
    )

    static let contextOptions = [
        4096, 8192, 16_384, 32_768, 65_536, 131_072, 262_144,
    ]

    var estimatedKVCacheBytes: Int {
        ModelGeometry.kvCacheBytes(contextTokens: contextTokens)
    }

    func sanitized() -> GenerationSettings {
        var copy = self
        copy.temperature = min(max(copy.temperature, 0), 2)
        copy.topP = min(max(copy.topP, 0.1), 1)
        copy.topK = min(max(copy.topK, 0), 100)
        copy.repetitionPenalty = min(max(copy.repetitionPenalty, 1), 1.5)
        copy.maxTokens = min(max(copy.maxTokens, 128), 4096)
        if !Self.contextOptions.contains(copy.contextTokens) {
            copy.contextTokens = ModelCatalog.defaultContextTokens
        }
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
