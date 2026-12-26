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
