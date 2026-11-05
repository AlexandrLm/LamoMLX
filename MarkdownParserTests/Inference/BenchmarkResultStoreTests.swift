import Foundation
import Testing

@testable import LamoMLX

struct BenchmarkResultStoreTests {
    private func makeStore() throws -> (BenchmarkResultStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "LamoMLXBenchmark-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        return (BenchmarkResultStore(directory: directory), directory)
    }

    private func makeDevice(
        machine: String = "Mac15,10",
        chip: String? = "Apple M4 Pro",
        os: String = "macOS 27.0",
        memory: Int = 24_000_000_000
    ) -> BenchmarkDevice {
        BenchmarkDevice(
            machine: machine, chip: chip, os: os, physicalMemoryBytes: memory)
    }

    private func makeResult(
        model: ModelVariant = .fourBit,
        device: BenchmarkDevice,
        score: Int = 1,
        decode: Double = 12
    ) -> BenchmarkResult {
        let caseResult = BenchmarkCaseResult(
            id: "math-basket",
            title: "Составная задача",
            category: .math,
            passed: true,
            answer: "5",
            durationSeconds: 1.5,
            timeToFirstToken: 0.2,
            tokensPerSecond: decode,
            generatedTokens: 8,
            error: nil)
        let stats = BenchmarkStats(
            loadSeconds: 3,
            timeToFirstTokenMedian: 0.2,
            timeToFirstTokenP90: 0.25,
            decodeTokensPerSecondMedian: decode,
            decodeTokensPerSecondP90: decode + 1,
            peakMemoryBytes: 123,
            speedSamples: [
                BenchmarkSample(
                    timeToFirstToken: 0.2, decodeTokensPerSecond: decode,
                    generatedTokens: 8)
            ],
            categoryScores: [
                BenchmarkCategoryScore(category: .math, passed: 1, total: 1)
            ])
        return BenchmarkResult(
            model: model,
            suiteVersion: BenchmarkSuite.version,
            score: score,
            caseCount: 1,
            stats: stats,
            caseResults: [caseResult],
            device: device)
    }

    @Test func resultsRoundTripThroughStore() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let device = makeDevice()
        store.save([makeResult(device: device)])

        let loaded = store.load(for: device)
        #expect(loaded.count == 1)
        #expect(loaded.first?.model.id == ModelVariant.fourBit.id)
        #expect(loaded.first?.score == 1)
        #expect(loaded.first?.caseResults.first?.category == .math)
        #expect(loaded.first?.caseResults.first?.passed == true)
        #expect(loaded.first?.caseResults.first?.generatedTokens == 8)
        #expect(loaded.first?.stats.decodeTokensPerSecondP90 == 13)
        #expect(loaded.first?.stats.categoryScores.first?.category == .math)
        #expect(loaded.first?.device.identifier == device.identifier)
    }

    @Test func measurementsOfOtherDevicesSurviveASave() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let phone = makeDevice(
            machine: "iPhone17,1", chip: nil, os: "iOS 27.0",
            memory: 8_000_000_000)
        let mac = makeDevice()

        store.save([makeResult(device: phone)])
        store.save([makeResult(model: .optiQ4Bit, device: mac)])

        #expect(store.load(for: phone).count == 1)
        #expect(store.load(for: phone).first?.model.id == ModelVariant.fourBit.id)
        #expect(store.load(for: mac).count == 1)
        #expect(store.load(for: mac).first?.model.id == ModelVariant.optiQ4Bit.id)
    }

    @Test func rerunReplacesOnlyThatModelOnThisDevice() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let device = makeDevice()
        store.save([
            makeResult(model: .fourBit, device: device, score: 1, decode: 10),
            makeResult(model: .optiQ4Bit, device: device, score: 1, decode: 11),
        ])
        store.save([
            makeResult(model: .fourBit, device: device, score: 1, decode: 99)
        ])

        let loaded = store.load(for: device)
        #expect(loaded.count == 2)
        #expect(
            loaded.first {
                $0.model.id == ModelVariant.fourBit.id
            }?.stats.decodeTokensPerSecondMedian == 99)
        #expect(
            loaded.first {
                $0.model.id == ModelVariant.optiQ4Bit.id
            }?.stats.decodeTokensPerSecondMedian == 11)
    }
}
