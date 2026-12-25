import Foundation

/// Process-wide cache, request coalescing and rate limiting for searches.
/// They are shared by every chat and never own a URL session.

// MARK: - Cache

/// Short cache: a repeated query within a conversation does not hit the
/// network. Empty results expire sooner so a newly published page is not
/// hidden for the whole TTL.
actor SearchCache {
    private struct Entry {
        let value: WebSearchTool.Found
        let date: Date
        let ttl: TimeInterval
    }

    private var entries: [String: Entry] = [:]
    /// Entries hold whole pages.
    private let capacity = 8

    func value(for key: String) -> WebSearchTool.Found? {
        guard let entry = entries[key] else { return nil }
        guard Date().timeIntervalSince(entry.date) < entry.ttl else {
            entries[key] = nil
            return nil
        }
        return entry.value
    }

    func store(
        _ value: WebSearchTool.Found,
        for key: String,
        ttl: TimeInterval
    ) {
        if entries.count >= capacity,
            let oldest = entries.min(by: { $0.value.date < $1.value.date })?.key
        {
            entries[oldest] = nil
        }
        entries[key] = Entry(value: value, date: Date(), ttl: ttl)
    }
}

/// Coalesces identical concurrent searches: one model turn and an automatic
/// retry must not produce two identical requests.
actor SearchInFlight {
    private var tasks: [String: (id: UUID, task: Task<WebSearchTool.Found, Error>)] =
        [:]

    /// Returns the running task for `key`, or starts one. `ownerID` is `nil`
    /// for a joiner and set for the caller that started the request.
    func joinOrStart(
        _ key: String,
        make: @escaping @Sendable () async throws -> WebSearchTool.Found
    ) -> (task: Task<WebSearchTool.Found, Error>, ownerID: UUID?) {
        if let running = tasks[key] {
            return (running.task, nil)
        }
        let id = UUID()
        let task = Task { try await make() }
        tasks[key] = (id, task)
        return (task, id)
    }

    func remove(_ key: String, id: UUID) {
        guard tasks[key]?.id == id else { return }
        tasks[key] = nil
    }
}

/// A small token bucket shared by all chats, so a stream of tool calls cannot
/// hammer the search endpoint. Cached responses do not consume tokens.
actor SearchThrottle {
    private var timestamps: [Date] = []
    private let limit = 30
    private let window: TimeInterval = 60
    private var pausedUntil: [SearchConfiguration.Provider: Date] = [:]

    /// Seconds until the service may be asked again, or nil when it may be now.
    func pause(of provider: SearchConfiguration.Provider) -> TimeInterval? {
        guard let left = pausedUntil[provider]?.timeIntervalSinceNow, left > 0 else {
            pausedUntil[provider] = nil
            return nil
        }
        return left
    }

    func pause(_ provider: SearchConfiguration.Provider, for interval: TimeInterval) {
        pausedUntil[provider] = Date().addingTimeInterval(min(interval, 600))
    }

    /// Returns the number of seconds to wait, or `nil` when a request is allowed.
    func check() -> TimeInterval? {
        let now = Date()
        timestamps.removeAll { now.timeIntervalSince($0) >= window }
        guard timestamps.count >= limit else {
            timestamps.append(now)
            return nil
        }
        let oldest = timestamps[0]
        return max(1, window - now.timeIntervalSince(oldest))
    }
}
