import Foundation

/// Switches for retrievals that are still being evaluated. Every flag defaults
/// to off, so shipping a build with an unfinished v2 path is safe. Pure
/// analysis code reads a passed-in value instead of `current`; only the UI and
/// top-level entry points read `UserDefaults`.
nonisolated struct MemoryFeatureFlags: Codable, Equatable, Sendable {
    var ftsV2Read: Bool
    var retrievalV2: Bool

    static let storageKey = "memoryFlags.v1"

    init(ftsV2Read: Bool = false, retrievalV2: Bool = false) {
        self.ftsV2Read = ftsV2Read
        self.retrievalV2 = retrievalV2
    }

    /// Missing keys mean `false`, so an older blob never enables a new path.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ftsV2Read =
            try container.decodeIfPresent(Bool.self, forKey: .ftsV2Read) ?? false
        retrievalV2 =
            try container.decodeIfPresent(Bool.self, forKey: .retrievalV2) ?? false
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
