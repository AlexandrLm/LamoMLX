import Foundation
import Testing

@testable import LamoMLX

struct BenchmarkResultStoreTests {
    @Test func resultsRoundTripThroughStore() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LamoMLXBenchmark-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let model = ModelCatalog.variants[0]
        let caseResult = BenchmarkCaseResult(
            id: "math-basket",
            title: "Составная задача",
            category: .math,
            passed: true,
            answer: "5",
            durationSeconds: 1.5,
            timeToFirstToken: 0.2,
            tokensPerSecond: 12,
            error: nil
        )
        let result = BenchmarkResult(
            model: model,
            suiteVersion: BenchmarkSuite.version,
            score: 1,
            caseCount: 1,
            tokensPerSecond: 12,
            timeToFirstToken: 0.2,
            loadSeconds: 3,
            memoryBytes: 123,
            caseResults: [caseResult],
            error: nil
        )

        let store = BenchmarkResultStore(directory: directory)
        store.save([result])

        let loaded = store.load()
        #expect(loaded.count == 1)
        #expect(loaded.first?.model.id == model.id)
        #expect(loaded.first?.score == 1)
        #expect(loaded.first?.caseResults.first?.category == .math)
        #expect(loaded.first?.caseResults.first?.passed == true)
    }
}
