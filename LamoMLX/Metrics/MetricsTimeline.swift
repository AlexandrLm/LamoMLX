import Foundation

/// Rolling history of system readings for the live charts. Bounded by both a
/// time window and a point cap, so memory stays constant however long the
/// sheet stays open.
nonisolated struct MetricsTimeline: Equatable {
    struct Point: Equatable {
        /// Seconds on a monotonic clock (`ProcessInfo.systemUptime`).
        let time: TimeInterval
        let memory: Int?
    }

    static let window: TimeInterval = 90
    static let capacity = 240

    private(set) var points: [Point] = []

    var latestTime: TimeInterval? { points.last?.time }

    /// Largest reading inside the window; scales the chart and its caption.
    var peakMemory: Int? {
        points.compactMap(\.memory).max()
    }

    mutating func append(_ point: Point) {
        // A clock that went backwards (should not happen on a monotonic
        // clock) would break bucketing; start over instead.
        if let last = points.last, point.time < last.time {
            points.removeAll(keepingCapacity: true)
        }
        points.append(point)

        // One point older than the window stays, so the oldest column is
        // still filled when samples are sparse while idle.
        let horizon = point.time - Self.window
        if let firstInside = points.firstIndex(where: { $0.time >= horizon }), firstInside > 1 {
            points.removeFirst(firstInside - 1)
        }
        if points.count > Self.capacity {
            points.removeFirst(points.count - Self.capacity)
        }
    }

    /// Maximum reading per time bucket across the window, oldest first. A
    /// bucket without samples repeats the previous value: memory does not
    /// drop to zero between two readings. Buckets before the first sample
    /// stay nil and draw as empty cells.
    func memoryBuckets(count: Int) -> [Int?] {
        guard count > 0 else { return [] }
        // The chart asks for its columns before the first sample as well.
        guard let end = latestTime else { return Array(repeating: nil, count: count) }
        let start = end - Self.window
        let width = Self.window / Double(count)
        var buckets = [Int?](repeating: nil, count: count)

        for point in points {
            guard let memory = point.memory else { continue }
            let offset = point.time - start
            let index = offset < 0 ? 0 : min(Int(offset / width), count - 1)
            buckets[index] = max(buckets[index] ?? 0, memory)
        }

        var carried: Int?
        for index in buckets.indices {
            if let value = buckets[index] {
                carried = value
            } else {
                buckets[index] = carried
            }
        }
        return buckets
    }
}

/// Decode speed while an answer streams, estimated from how fast the visible
/// text and reasoning grow between two samples. The engine reports the exact
/// figure only when the answer ends; this one is labeled with ≈ in the UI.
nonisolated struct LiveSpeedEstimator: Equatable {
    /// Weight of the newest reading. Smooths the jumps that 40 ms chunk
    /// coalescing causes without lagging more than a couple of samples.
    static let smoothing = 0.6
    /// Shorter intervals are noise: the UI flushes text in 40 ms batches.
    static let minimumInterval: TimeInterval = 0.2

    private var messageID: UUID?
    private var lastBytes = 0
    private var lastTime: TimeInterval = 0
    private(set) var tokensPerSecond: Double?

    mutating func reset() {
        self = LiveSpeedEstimator()
    }

    /// Feeds the streaming message's size. Nothing is reported until text
    /// starts arriving, so prompt prefill does not show as zero speed.
    mutating func observe(messageID: UUID, bytes: Int, time: TimeInterval) {
        guard messageID == self.messageID, bytes >= lastBytes else {
            self.messageID = messageID
            lastBytes = bytes
            lastTime = time
            tokensPerSecond = nil
            return
        }

        let interval = time - lastTime
        guard interval >= Self.minimumInterval else { return }
        defer {
            lastBytes = bytes
            lastTime = time
        }
        guard bytes > 0 else { return }

        // Fractional on purpose: integer token rounding would zero out the
        // few bytes a slow model adds in one interval.
        let tokens = Double(bytes - lastBytes) / Double(MetricsFormatter.bytesPerToken)
        let instant = tokens / interval
        if let previous = tokensPerSecond {
            tokensPerSecond = previous + (instant - previous) * Self.smoothing
        } else if instant > 0 {
            tokensPerSecond = instant
        }
    }
}
