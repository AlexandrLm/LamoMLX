import Foundation
import Testing

@testable import LamoMLX

@MainActor
struct MemoryMetricsTests {
    @Test func aggregatesCountersPerDay() async throws {
        let store = try MemoryStore.inMemory()
        let metrics = MemoryMetrics(store: store, flushInterval: .seconds(60))

        await metrics.inc("retrieval.search.count")
        await metrics.inc("retrieval.search.count")
        await metrics.inc("retrieval.search.count", by: 3)
        await metrics.observe("retrieval.latency_ms", value: 10)
        await metrics.observe("retrieval.latency_ms", value: 30)
        await metrics.flush()

        let rows = try await store.metricsSnapshot(days: 1)
        let search = try #require(rows.first { $0.key == "retrieval.search.count" })
        #expect(search.count == 5)
        #expect(search.sum == 0)

        let latency = try #require(rows.first { $0.key == "retrieval.latency_ms" })
        #expect(latency.count == 2)
        #expect(latency.sum == 40)
        #expect(latency.max == 30)

        await metrics.inc("retrieval.search.count")
        await metrics.flush()
        let updated = try await store.metricsSnapshot(days: 1)
        #expect(updated.first { $0.key == "retrieval.search.count" }?.count == 6)
    }

    @Test func searchAndSaveRecordCounters() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXMemoryMetricsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let controller = MemoryController(
            engine: SilentEngine(),
            historyStore: ChatHistoryStore(directory: directory))
        let store = try #require(controller.store)

        let fact = MemoryItem(
            kind: .semantic, text: "Пользователь любит собак породы корги")
        try await store.insert(fact, sources: [])

        let searchResults = await controller.search(query: "корги")
        #expect(!searchResults.isEmpty)
        let searchWait = await wait(
            for: "retrieval.search.count", metrics: controller.metrics, store: store)
        let searchRow = try #require(searchWait)
        #expect(searchRow.count == 1)
        let modeWait = await wait(
            for: "retrieval.mode.keywordOnly", metrics: controller.metrics,
            store: store)
        let modeRow = try #require(modeWait)
        #expect(modeRow.count == 1)
        let latencyWait = await wait(
            for: "retrieval.latency_ms", metrics: controller.metrics, store: store)
        let latencyRow = try #require(latencyWait)
        #expect(latencyRow.count == 1)

        let candidate = MemoryExtractionCandidate(
            kind: .semantic,
            subject: "я",
            predicate: "любит",
            object: "кофе без сахара",
            importance: 0.6,
            confidence: 0.8,
            quote: "люблю кофе без сахара",
            text: "Пользователь любит кофе без сахара")
        await controller.save(
            [candidate], conversationID: nil, messageIDsByQuote: [:])
        let savedWait = await wait(
            for: "extraction.saved", metrics: controller.metrics, store: store)
        let savedRow = try #require(savedWait)
        #expect(savedRow.count == 1)
        let totalWait = await wait(
            for: "extraction.candidate.total", metrics: controller.metrics,
            store: store)
        let totalRow = try #require(totalWait)
        #expect(totalRow.count == 1)
    }

    /// Recording uses a fire-and-forget `Task`, so the test flushes and polls
    /// instead of assuming the task already ran.
    private func wait(
        for key: String,
        metrics: MemoryMetrics,
        store: MemoryStore
    ) async -> MemoryMetricRow? {
        for _ in 0..<100 {
            await metrics.flush()
            if let row = try? await store.metricsSnapshot(days: 1)
                .first(where: { $0.key == key })
            {
                return row
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }
}
