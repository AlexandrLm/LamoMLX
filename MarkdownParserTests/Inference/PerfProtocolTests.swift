import Foundation
import Testing

@testable import LamoMLX

private struct InfiniteTokenSource: PerfTokenSource {
    mutating func next() -> Int? { 7 }
}

private struct FiniteTokenSource: PerfTokenSource {
    var remaining: Int
    mutating func next() -> Int? {
        guard remaining > 0 else { return nil }
        remaining -= 1
        return 1
    }
}

/// Counts `next()` calls so a test can see where each mark was taken.
private final class CallLog {
    var calls = 0
}

private struct CountingTokenSource: PerfTokenSource {
    let log: CallLog
    var remaining: Int
    mutating func next() -> Int? {
        guard remaining > 0 else { return nil }
        remaining -= 1
        log.calls += 1
        return 1
    }
}

struct PerfProtocolTests {
    @Test func firstTokenEndsTTFTAndIsNotDecode() throws {
        let log = CallLog()
        var source = CountingTokenSource(log: log, remaining: 1_000)
        let marks = try #require(
            PerfProtocol.splitAtFirstToken(
                source: &source, decodeTokens: 256, mark: { log.calls }))
        // TTFT mark comes right after the first `next()`, which waits for
        // the prompt pass.
        #expect(marks.firstToken == 1)
        // Exactly 256 decode tokens after the first one.
        #expect(marks.end == 257)
        #expect(marks.decodedTokens == 256)
    }

    @Test func splitAtFirstTokenHandlesShortAndEmptySources() throws {
        let log = CallLog()
        var short = CountingTokenSource(log: log, remaining: 3)
        let marks = try #require(
            PerfProtocol.splitAtFirstToken(
                source: &short, decodeTokens: 256, mark: { log.calls }))
        #expect(marks.decodedTokens == 2)

        var empty = CountingTokenSource(log: CallLog(), remaining: 0)
        #expect(
            PerfProtocol.splitAtFirstToken(
                source: &empty, decodeTokens: 256, mark: { 0 }) == nil)
    }

    @Test func sliceTokensHasExactLength() {
        let tokens = [1, 2, 3]
        #expect(PerfProtocol.sliceTokens(tokens, to: 8) == [1, 2, 3, 1, 2, 3, 1, 2])
        #expect(PerfProtocol.sliceTokens(tokens, to: 2) == [1, 2])
        #expect(PerfProtocol.sliceTokens(tokens, to: 0).isEmpty)
        #expect(PerfProtocol.sliceTokens([], to: 10).isEmpty)
    }

    @Test func decodeCountIsExactlyN() {
        var infinite = InfiniteTokenSource()
        #expect(PerfProtocol.decodeCount(source: &infinite, limit: 256) == 256)

        var finite = FiniteTokenSource(remaining: 5)
        #expect(PerfProtocol.decodeCount(source: &finite, limit: 256) == 5)
    }

    @Test func shuffleIsDeterministicAndAPermutation() {
        let items = Array(0..<20)
        let first = PerfProtocol.shuffled(items, seed: 2027)
        let second = PerfProtocol.shuffled(items, seed: 2027)
        let other = PerfProtocol.shuffled(items, seed: 2028)
        #expect(first == second)
        #expect(first != other)
        #expect(first.sorted() == items)
    }

    @Test func scenariosUseFixedLengths() {
        let scenarios = PerfProtocol.scenarios(
            prefillLengths: [128, 1024, 4096, 8192],
            decodeTokens: 256,
            warmups: 1,
            reps: 10
        )
        #expect(scenarios.map(\.prefillTokens) == [128, 1024, 4096, 8192])
        #expect(scenarios.allSatisfy { $0.decodeTokens == 256 })
        #expect(scenarios.allSatisfy { $0.warmups == 1 && $0.reps == 10 })
        #expect(scenarios.first?.name == "prefill_128_decode_256")
        #expect(
            PerfProtocol.scenarios(kvBits: 8).first?.name
                == "prefill_128_decode_256_kv8"
        )
    }

    @Test func configDefaults() {
        let config = PerfRunConfig()
        #expect(config.resolvedPrefillTokens == [128, 1024, 4096, 8192])
        #expect(config.resolvedDecodeTokens == 256)
        #expect(config.resolvedWarmups == 1)
        #expect(config.resolvedReps == 10)
        #expect(config.resolvedSeed == 2027)
        #expect(config.resolvedLongRunSeconds == 600)
        #expect(config.resolvedLongRunSampleSeconds == 5)
        #expect(config.resolvedCooldownSeconds == 5)
    }

    @Test func configDecodesSnakeCaseAndCamelCase() throws {
        let snake = """
            {"variants":["m"],"prefill_tokens":[128,1024],"decode_tokens":32,
             "warmups":0,"reps":2,"seed":7,"long_run_seconds":60,
             "long_run_sample_seconds":2,"cooldown_seconds":3,"kv_bits":8,
             "kv_group_size":32,"quantized_kv_start":10,"output_dir":"/tmp/out"}
            """
        let decoded = try JSONDecoder().decode(
            PerfRunConfig.self, from: Data(snake.utf8))
        #expect(decoded.variants == ["m"])
        #expect(decoded.resolvedPrefillTokens == [128, 1024])
        #expect(decoded.resolvedDecodeTokens == 32)
        #expect(decoded.resolvedWarmups == 0)
        #expect(decoded.resolvedReps == 2)
        #expect(decoded.resolvedSeed == 7)
        #expect(decoded.resolvedLongRunSeconds == 60)
        #expect(decoded.resolvedLongRunSampleSeconds == 2)
        #expect(decoded.resolvedCooldownSeconds == 3)
        #expect(decoded.kvBits == 8)
        #expect(decoded.resolvedKVGroupSize == 32)
        #expect(decoded.resolvedQuantizedKVStart == 10)
        #expect(decoded.outputDir == "/tmp/out")

        let camel = "{\"prefillTokens\":[256],\"decodeTokens\":16}"
        let fromCamel = try JSONDecoder().decode(
            PerfRunConfig.self, from: Data(camel.utf8))
        #expect(fromCamel.resolvedPrefillTokens == [256])
        #expect(fromCamel.resolvedDecodeTokens == 16)

        let encoded = try JSONEncoder().encode(decoded)
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(text.contains("\"kv_bits\":8"))
        #expect(text.contains("\"long_run_seconds\":60"))
        #expect(text.contains("\"cooldown_seconds\":3"))
    }

    @Test func stopTokensUseGenerationConfigAndTokenizerIDs() {
        let data = Data("{\"eos_token_id\":[124900,124901]}".utf8)
        #expect(PerfStopTokens.parseGenerationConfig(data) == [124900, 124901])
        let single = Data("{\"eos_token_id\":7}".utf8)
        #expect(PerfStopTokens.parseGenerationConfig(single) == [7])
        let resolved = PerfStopTokens.resolve(
            generationConfig: data, tokenizerEosId: 5, imEndId: 124900)
        #expect(resolved == [5, 124900, 124901])
        #expect(PerfStopTokens.parseGenerationConfig(Data("{}".utf8)).isEmpty)
    }

    @Test func secondsFromDuration() {
        #expect(abs(PerfProtocol.seconds(.seconds(1)) - 1.0) < 1e-9)
        #expect(abs(PerfProtocol.seconds(.milliseconds(1500)) - 1.5) < 1e-9)
    }

    @Test func energyDeltaIsNilForEmptyOrNegativeWindow() {
        #expect(PerfProbes.joulesDelta(start: nil, end: 100) == nil)
        #expect(PerfProbes.joulesDelta(start: 100, end: nil) == nil)
        #expect(PerfProbes.joulesDelta(start: 100, end: 100) == nil)
        #expect(PerfProbes.joulesDelta(start: 200, end: 100) == nil)
        #expect(PerfProbes.joulesDelta(start: 1_000_000_000, end: 2_500_000_000) == 1.5)
    }

    @Test func packageResolvedParsesPinnedVersions() throws {
        let json = """
            {
              "pins": [
                {"identity": "mlx-swift", "state": {"version": "0.33.1"}},
                {"identity": "mlx-swift-lm", "state": {"revision": "dd8fa1f7219a26a2e04d18ea543ef1313d0ac41f"}}
              ]
            }
            """
        let parsed = PerfManifest.parsePackageResolved(Data(json.utf8))
        #expect(parsed.mlxSwift == "0.33.1")
        #expect(parsed.mlxSwiftLM == "dd8fa1f7219a26a2e04d18ea543ef1313d0ac41f")
    }

    @Test func sampleJSONLMatchesSnapshot() throws {
        let sample = PerfSample(
            protocolVersion: "1.0.0",
            runId: "run-1",
            device: "Mac15,3",
            os: "macOS 27.2",
            model: "LiquidAI/LFM3-1.7B-MLX-4bit",
            quant: "4-bit",
            kvBits: nil,
            scenario: "prefill_128_decode_256",
            rep: 3,
            warmup: false,
            prefillTokens: 128,
            decodeTokens: 256,
            prefillS: 0.1,
            ttftS: 0.12,
            decodeS: 2.5,
            mlxPeakBytes: 1000,
            mlxActiveBytes: 800,
            mlxCacheBytes: 200,
            physFootprintBytes: 2000,
            energyPrefillJ: 0.5,
            energyDecodeJ: 4.8,
            thermalBefore: "nominal",
            thermalAfter: "fair",
            cooldownWaitS: nil,
            batteryLevel: nil,
            lowPowerMode: false,
            charging: false
        )
        let line = try PerfExport.encodeLine(sample)
        let expected = """
            {"battery_level":null,"charging":false,"cooldown_wait_s":null,\
            "decode_s":2.5,"decode_tokens":256,"device":"Mac15,3",\
            "energy_decode_j":4.8,"energy_prefill_j":0.5,"kv_bits":null,\
            "low_power_mode":false,"mlx_active_bytes":800,"mlx_cache_bytes":200,\
            "mlx_peak_bytes":1000,"model":"LiquidAI/LFM3-1.7B-MLX-4bit",\
            "os":"macOS 27.2","phys_footprint_bytes":2000,"prefill_s":0.1,\
            "prefill_tokens":128,"protocol_version":"1.0.0","quant":"4-bit",\
            "rep":3,"run_id":"run-1","scenario":"prefill_128_decode_256",\
            "thermal_after":"fair","thermal_before":"nominal","ttft_s":0.12,\
            "warmup":false}
            """
        #expect(line == expected)
    }

    @Test func writeRunWritesThreeFiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("perf-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sample = PerfSample(
            protocolVersion: "1.0.0", runId: "run-1", device: "Mac15,3",
            os: "macOS 27.2", model: "m", quant: "4-bit", kvBits: nil,
            scenario: "prefill_128_decode_256", rep: 0, warmup: false,
            prefillTokens: 128, decodeTokens: 256, prefillS: 0.1, ttftS: 0.12,
            decodeS: 2.5, mlxPeakBytes: 1000, mlxActiveBytes: 800,
            mlxCacheBytes: 200, physFootprintBytes: 2000, energyPrefillJ: nil,
            energyDecodeJ: nil, thermalBefore: "nominal", thermalAfter: "nominal",
            cooldownWaitS: nil, batteryLevel: nil, lowPowerMode: false,
            charging: false
        )
        let manifest = PerfManifest(
            manifestVersion: "1.0.0", protocolVersion: "1.0.0", runId: "run-1",
            startedAt: "2026-12-18T00:00:00Z", appVersion: "1.0", appBuild: "1",
            appGitCommit: nil, buildConfiguration: "Release",
            optimizationLevel: "-O", device: "Mac15,3", os: "macOS 27.2",
            physicalMemoryBytes: 1, mlxSwiftVersion: "0.33.1",
            mlxCoreVersion: "0.32.5",
            mlxSwiftLMRevision: "dd8fa1f", models: [], config: PerfRunConfig(),
            preflightWarnings: []
        )
        let url = try PerfExport.writeRun(
            runId: "run-1", samples: [sample], longRun: [], manifest: manifest,
            outputDir: directory.path
        )
        let samples = try String(
            contentsOf: url.appendingPathComponent("samples.jsonl"), encoding: .utf8)
        let longRun = try String(
            contentsOf: url.appendingPathComponent("long_run.jsonl"), encoding: .utf8)
        let manifestData = try Data(
            contentsOf: url.appendingPathComponent("manifest.json"))
        #expect(samples.split(separator: "\n").count == 1)
        #expect(longRun.isEmpty)
        let decoded = try JSONDecoder().decode(PerfManifest.self, from: manifestData)
        #expect(decoded.runId == "run-1")
    }

    @Test func longRunSampleJSONLMatchesSnapshot() throws {
        let sample = PerfLongRunSample(
            protocolVersion: "1.0.0",
            runId: "run-1",
            device: "iPhone17,1",
            os: "iOS 27.2",
            model: "LiquidAI/LFM3-1.7B-MLX-4bit",
            quant: "4-bit",
            elapsedS: 5.0,
            tokens: 120,
            tokensPerSecond: 24.0,
            energyJ: 1.2,
            joulesPerToken: 0.01,
            thermalState: "fair",
            batteryLevel: 0.8,
            lowPowerMode: false,
            charging: true
        )
        let line = try PerfExport.encodeLine(sample)
        let expected = """
            {"battery_level":0.8,"charging":true,"device":"iPhone17,1",\
            "elapsed_s":5,"energy_j":1.2,"joules_per_token":0.01,\
            "low_power_mode":false,"model":"LiquidAI/LFM3-1.7B-MLX-4bit",\
            "os":"iOS 27.2","protocol_version":"1.0.0","quant":"4-bit",\
            "run_id":"run-1","thermal_state":"fair","tokens":120,\
            "tokens_per_second":24}
            """
        #expect(line == expected)
    }
}
