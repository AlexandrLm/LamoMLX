import Foundation
import Testing

@testable import LamoMLX

struct MetricsTimelineTests {
    @Test func keepsOnePointBeforeTheWindow() {
        var timeline = MetricsTimeline()
        for second in 0...200 {
            timeline.append(.init(time: TimeInterval(second), memory: second))
        }

        let horizon = 200 - MetricsTimeline.window
        let times = timeline.points.map(\.time)
        #expect(times.first == horizon - 1)
        #expect(times.dropFirst().allSatisfy { $0 >= horizon })
        #expect(timeline.latestTime == 200)
    }

    @Test func capsPointCountInsideTheWindow() {
        var timeline = MetricsTimeline()
        for index in 0..<(MetricsTimeline.capacity + 60) {
            timeline.append(.init(time: Double(index) * 0.1, memory: 1))
        }
        #expect(timeline.points.count == MetricsTimeline.capacity)
    }

    @Test func clockGoingBackwardsStartsOver() {
        var timeline = MetricsTimeline()
        timeline.append(.init(time: 50, memory: 1))
        timeline.append(.init(time: 10, memory: 2))
        #expect(timeline.points == [.init(time: 10, memory: 2)])
    }

    @Test func bucketsBeforeFirstSampleStayEmpty() {
        var timeline = MetricsTimeline()
        timeline.append(.init(time: 100, memory: 30))
        #expect(timeline.memoryBuckets(count: 4) == [nil, nil, nil, 30])
        #expect(timeline.memoryBuckets(count: 0).isEmpty)
    }

    /// The chart draws one column per entry, also before the first sample.
    @Test func aTimelineWithoutSamplesStillFillsEveryColumn() {
        #expect(MetricsTimeline().memoryBuckets(count: 3) == [nil, nil, nil])
    }

    @Test func emptyBucketsCarryThePreviousReading() {
        var timeline = MetricsTimeline()
        timeline.append(.init(time: 11, memory: 10))
        timeline.append(.init(time: 100, memory: 30))
        // Window 10...100 in three 30 s buckets: the first sample lands in
        // bucket 0, nothing in bucket 1, the newest in bucket 2.
        #expect(timeline.memoryBuckets(count: 3) == [10, 10, 30])
        #expect(timeline.peakMemory == 30)
    }

    @Test func bucketKeepsTheLargestReading() {
        var timeline = MetricsTimeline()
        timeline.append(.init(time: 99, memory: 50))
        timeline.append(.init(time: 99.5, memory: 20))
        timeline.append(.init(time: 100, memory: nil))
        #expect(timeline.memoryBuckets(count: 2) == [nil, 50])
    }
}
