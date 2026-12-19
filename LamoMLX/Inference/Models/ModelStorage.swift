import Foundation

/// Disk measurements for the model cache. Pure file-system code, safe off
/// the main actor.
nonisolated enum ModelStorage {
    /// Kept free after a download so the system, the chat history and the
    /// notebooks still have room.
    static let reserveBytes = 512 * 1024 * 1024

    /// Bytes still missing for a download, or nil when it fits. `available`
    /// nil means the volume did not answer; the download is then allowed.
    static func shortfall(needed: Int, alreadyOnDisk: Int, available: Int?) -> Int? {
        guard let available else { return nil }
        let remaining = max(0, needed - max(0, alreadyOnDisk)) + reserveBytes
        return remaining > available ? remaining - available : nil
    }

    /// Allocated size of the regular files under `directory`. Snapshot
    /// folders in the Hugging Face cache hold symlinks to blobs, so links are
    /// skipped and every file is counted once.
    static func allocatedBytes(in directory: URL) -> Int {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
        ]
        guard
            let enumerator = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: Array(keys))
        else { return 0 }
        var total = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: keys),
                values.isSymbolicLink != true, values.isRegularFile == true
            else { continue }
            total += values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0
        }
        return total
    }

    /// Free space for important data on the volume that holds `url`. The
    /// cache folder may not exist yet, so the nearest existing parent is asked.
    static func availableBytes(near url: URL) -> Int? {
        var candidate = url
        let manager = FileManager.default
        while !manager.fileExists(atPath: candidate.path), candidate.pathComponents.count > 1 {
            candidate.deleteLastPathComponent()
        }
        guard
            let values = try? candidate.resourceValues(forKeys: [
                .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
            ])
        else { return nil }
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            return Int(important)
        }
        return values.volumeAvailableCapacity
    }
}

/// When each chat checkpoint was last loaded, so the storage screen can point
/// at models nobody uses.
nonisolated enum ModelUsageLog {
    private static let key = "modelLastUsed.v1"

    static func record(_ id: String, at date: Date = Date(), defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        all[id] = date.timeIntervalSince1970
        defaults.set(all, forKey: key)
    }

    static func lastUsed(_ id: String, defaults: UserDefaults = .standard) -> Date? {
        guard let all = defaults.dictionary(forKey: key) as? [String: Double],
            let seconds = all[id]
        else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func forget(_ id: String, defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        all[id] = nil
        defaults.set(all, forKey: key)
    }

    /// A model idle for this long is suggested for removal.
    static let staleInterval: TimeInterval = 30 * 24 * 60 * 60

    static func isStale(_ id: String, now: Date = Date(), defaults: UserDefaults = .standard)
        -> Bool
    {
        guard let last = lastUsed(id, defaults: defaults) else { return false }
        return now.timeIntervalSince(last) > staleInterval
    }
}
