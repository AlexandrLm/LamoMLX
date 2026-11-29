import Foundation

/// Feature switches read at retrieval entry points. The ranker receives a
/// snapshot so settings changes cannot alter an in-flight search.
nonisolated struct MemoryFeatureFlags: Codable, Equatable, Sendable {
    var ftsV2Read: Bool
    var retrievalV2: Bool

    static let storageKey = "memoryFlags.v1"

    /// The stemmed index passed the Phase 1 eval. Experimental ranking did
    /// not meet the joint recall and false-positive targets.
    init(ftsV2Read: Bool = true, retrievalV2: Bool = false) {
        self.ftsV2Read = ftsV2Read
        self.retrievalV2 = retrievalV2
    }

    /// A missing key for the shipped-on flag keeps the new default; a missing
    /// experimental flag stays off.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self()
        ftsV2Read =
            try container.decodeIfPresent(Bool.self, forKey: .ftsV2Read) ?? defaults.ftsV2Read
        retrievalV2 =
            try container.decodeIfPresent(Bool.self, forKey: .retrievalV2)
            ?? defaults.retrievalV2
    }

    static var current: MemoryFeatureFlags {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
            let decoded = try? JSONDecoder().decode(MemoryFeatureFlags.self, from: data)
        else { return MemoryFeatureFlags() }
        return decoded
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}
