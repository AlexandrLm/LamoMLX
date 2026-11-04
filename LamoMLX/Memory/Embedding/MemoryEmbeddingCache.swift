import Foundation

/// Small in-memory LRU for query embeddings. Queries repeat during a session
/// ("что я говорил про…"), and a 768-value vector is cheaper to reuse than to
/// recompute through MLX.
nonisolated final class MemoryEmbeddingCache: @unchecked Sendable {
    private struct Entry {
        var vector: [Float]
        var order: UInt64
    }

    private let capacity: Int
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var clock: UInt64 = 0

    init(capacity: Int = 128) {
        self.capacity = max(1, capacity)
    }

    func value(for key: String) -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[key] else { return nil }
        clock &+= 1
        entry.order = clock
        entries[key] = entry
        return entry.vector
    }

    func insert(_ vector: [Float], for key: String) {
        lock.lock()
        defer { lock.unlock() }
        clock &+= 1
        entries[key] = Entry(vector: vector, order: clock)
        if entries.count > capacity {
            let oldest = entries.min { $0.value.order < $1.value.order }?.key
            if let oldest { entries.removeValue(forKey: oldest) }
        }
    }

    func removeAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    static func key(
        provider: MemoryEmbeddingProviderID,
        modelID: String,
        dim: Int,
        version: Int,
        kind: MemoryEmbeddingKind,
        text: String
    ) -> String {
        let kindValue = kind == .query ? "q" : "d"
        return "\(provider.rawValue)|\(modelID)|\(dim)|\(version)|\(kindValue)|\(text)"
    }
}
