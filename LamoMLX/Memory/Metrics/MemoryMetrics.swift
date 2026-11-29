import Foundation
import os

/// UTC day key for aggregated counters. One row per `(day, key)` keeps the
/// table tiny and avoids storing individual events.
nonisolated enum MemoryMetricsDay {
    static func string(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

/// One pending or stored counter aggregate. `sum`/`max` matter for observed
/// values such as latency; counters only touch `count`.
nonisolated struct MemoryMetricDelta: Equatable, Sendable {
    var day: String
    var key: String
    var count: Int
    var sum: Double
    var max: Double
}

nonisolated struct MemoryMetricRow: Equatable, Sendable {
    var day: String
    var key: String
    var count: Int
    var sum: Double
    var max: Double

    init(_ delta: MemoryMetricDelta) {
        day = delta.day
        key = delta.key
        count = delta.count
        sum = delta.sum
        max = delta.max
    }
}

/// Buffers local counters and writes them in batches, so retrieval does not pay
/// for a SQLite write per query. Only keys and numbers are recorded: no query
/// text, no memory content, no identifiers.
actor MemoryMetrics {
    private struct BufferKey: Hashable {
        let day: String
        let key: String
    }

    private let store: MemoryStore?
    private let flushInterval: Duration
    private var buffer: [BufferKey: MemoryMetricDelta] = [:]
    private var flushTask: Task<Void, Never>?

    init(store: MemoryStore?, flushInterval: Duration = .seconds(5)) {
        self.store = store
        self.flushInterval = flushInterval
    }

    // MARK: - Recording

    func inc(_ key: String, by count: Int = 1) {
        guard count != 0 else { return }
        merge(
            MemoryMetricDelta(
                day: MemoryMetricsDay.string(for: Date()), key: key,
                count: count, sum: 0, max: 0))
        scheduleFlush()
    }

    func observe(_ key: String, value: Double) {
        guard value.isFinite else { return }
        merge(
            MemoryMetricDelta(
                day: MemoryMetricsDay.string(for: Date()), key: key,
                count: 1, sum: value, max: value))
        scheduleFlush()
    }

    func recordSearch(_ diagnostics: MemorySearchDiagnostics, resultCount: Int) {
        inc("retrieval.search.count")
        if resultCount == 0 {
            inc("retrieval.search.empty")
        }
        inc("retrieval.mode.\(diagnostics.mode.rawValue)")
        if let reason = diagnostics.keywordReason {
            inc("retrieval.keyword.reason.\(reason.rawValue)")
        }
        observe("retrieval.latency_ms", value: diagnostics.duration * 1_000)
    }

    func recordExtraction(
        candidates: Int,
        droppedForQuote: Int,
        droppedForPrivacy: Int,
        tombstoned: Int,
        duplicates: Int,
        saved: Int
    ) {
        inc("extraction.candidate.total", by: candidates)
        inc("extraction.drop.quote", by: droppedForQuote)
        inc("extraction.drop.privacy", by: droppedForPrivacy)
        inc("extraction.drop.tombstone", by: tombstoned)
        inc("extraction.drop.dup", by: duplicates)
        inc("extraction.saved", by: saved)
    }

    // MARK: - Flushing

    func flush() async {
        flushTask = nil
        guard let store, !buffer.isEmpty else { return }
        let rows = buffer.values.sorted {
            $0.day == $1.day ? $0.key < $1.key : $0.day < $1.day
        }
        buffer.removeAll()
        do {
            try await store.recordMetrics(rows)
        } catch {
            // Keep the numbers for the next attempt instead of losing them.
            for row in rows { merge(row) }
            AppLog.memory.error(
                "metrics flush failed: \(error, privacy: .public)")
        }
    }

    // MARK: - Helpers

    private func merge(_ delta: MemoryMetricDelta) {
        let key = BufferKey(day: delta.day, key: delta.key)
        guard var existing = buffer[key] else {
            buffer[key] = delta
            return
        }
        existing.count += delta.count
        existing.sum += delta.sum
        existing.max = Swift.max(existing.max, delta.max)
        buffer[key] = existing
    }

    private func scheduleFlush() {
        guard store != nil, flushTask == nil else { return }
        let interval = flushInterval
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: interval)
            await self?.flush()
        }
    }
}
